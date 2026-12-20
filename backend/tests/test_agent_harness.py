import asyncio
import logging
from dataclasses import replace
from datetime import UTC, datetime
from unittest.mock import AsyncMock
from uuid import uuid4

import pytest
from sqlalchemy import update
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from app.ai.harness import AgentHarness
from app.ai.registry import REGISTRY, Role, build_registry, tools_for
from app.ai.schemas import AssistantRequest, AssistantText
from app.db.models import Base, Trip, User
from app.routing.route_planner import RouteError


def make_harness(actor, sessions=None):
    model = AsyncMock()
    model.model = "test-model"
    model.generate.return_value = AssistantText(answer="Ответ")
    return AgentHarness(client=model, sessions=sessions, actor=actor, request_id="test-request")


def test_permissions_and_live_revocation(caplog):
    async def scenario():
        engine = create_async_engine("sqlite+aiosqlite://")
        sessions = async_sessionmaker(engine, expire_on_commit=False)
        async with engine.begin() as connection:
            await connection.run_sync(Base.metadata.create_all)
        try:
            async with sessions.begin() as session:
                driver = User(email="driver@example.com", full_name="Driver", password_hash="hash")
                admin = User(
                    email="admin@example.com",
                    full_name="Admin",
                    password_hash="hash",
                    is_admin=True,
                )
                session.add_all([driver, admin])
                await session.flush()
                now = datetime.now(UTC)
                session.add_all(
                    [
                        Trip(id=uuid4(), user_id=driver.id, started_at=now, route={}),
                        Trip(
                            id=uuid4(), user_id=admin.id, started_at=now, finished_at=now, route={}
                        ),
                    ]
                )

            user_run = make_harness(driver, sessions)
            admin_run = make_harness(admin, sessions)
            with pytest.raises(RouteError) as forbidden:
                await user_run.execute_tool("get_user_statistics", {})
            assert forbidden.value.status == 403
            assert user_run.tool_calls == 0
            with pytest.raises(RouteError) as unknown:
                await admin_run.execute_tool("sensitive-unknown-command", {})
            assert unknown.value.status == 403
            with pytest.raises(RouteError) as invalid:
                await user_run.execute_tool("get_my_trip_statistics", {"user_id": str(admin.id)})
            assert invalid.value.status == 422
            counts = await user_run.execute_tool("get_my_trip_statistics", {})
            assert counts.model_dump() == {"active": 1, "finished": 0}
            summary = await admin_run.execute_tool("get_user_statistics", {})
            assert summary.model_dump() == {"active": 2, "total": 2}

            async with sessions.begin() as session:
                await session.execute(
                    update(User).where(User.id == admin.id).values(is_admin=False)
                )
                await session.execute(
                    update(User).where(User.id == driver.id).values(is_active=False)
                )
            with pytest.raises(RouteError) as revoked:
                await admin_run.execute_tool("get_user_statistics", {})
            assert revoked.value.status == 403
            with pytest.raises(RouteError) as inactive:
                await user_run.execute_tool("get_my_trip_statistics", {})
            assert inactive.value.status == 401
            user_run.limits = replace(user_run.limits, tool_calls=user_run.tool_calls)
            with pytest.raises(RouteError) as exhausted:
                await user_run.execute_tool("get_my_trip_statistics", {})
            assert exhausted.value.status == 429
        finally:
            await engine.dispose()

    with caplog.at_level(logging.INFO, logger="uvicorn.error.routeopt.assistant"):
        asyncio.run(scenario())
    assert "assistant_tool_forbidden" in caplog.text
    assert "request_id=test-request" in caplog.text
    assert "sensitive-unknown-command" not in caplog.text
    assert "driver@example.com" not in caplog.text


@pytest.mark.parametrize(("admin", "limit"), [(False, 5), (True, 8)])
def test_model_call_budget_is_per_run(admin, limit):
    async def scenario():
        actor = User(id=uuid4(), is_active=True, is_admin=admin)
        run = make_harness(actor)
        question = AssistantRequest(question="Сколько ехать?")
        results = await asyncio.gather(
            *(run.answer(question) for _ in range(limit + 1)), return_exceptions=True
        )
        assert run.model_calls == limit
        assert isinstance(results[-1], RouteError)
        assert results[-1].status == 429
        assert all(result.answer == "Ответ" for result in results[:-1])
        assert make_harness(actor).model_calls == 0

    asyncio.run(scenario())


def test_timeout_counts_as_a_call():
    async def scenario():
        actor = User(id=uuid4(), is_active=True, is_admin=False)
        run = make_harness(actor)
        run.limits = replace(run.limits, model_timeout=0.01)

        async def blocked(*args, **kwargs):
            await asyncio.Event().wait()

        run._client.generate.side_effect = blocked
        with pytest.raises(RouteError) as error:
            await run.answer(AssistantRequest(question="Сколько ехать?"))
        assert error.value.status == 504
        assert run.model_calls == 1

    asyncio.run(scenario())


def test_registry_is_immutable_and_rejects_duplicates():
    definition = REGISTRY["get_my_trip_statistics"]
    with pytest.raises(ValueError):
        build_registry(definition, definition)
    with pytest.raises(TypeError):
        tools_for(Role.USER)["get_user_statistics"] = REGISTRY["get_user_statistics"]
    assert set(tools_for(Role.USER)) == {"get_my_trip_statistics"}
    assert set(tools_for(Role.ADMIN)) == {"get_my_trip_statistics", "get_user_statistics"}
