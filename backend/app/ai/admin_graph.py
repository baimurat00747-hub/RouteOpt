import re
from typing import Annotated, Literal, TypedDict

from langgraph.graph import END, START, StateGraph
from langgraph.runtime import Runtime
from pydantic import StringConstraints

from app.ai.harness import AgentHarness
from app.routing.route_planner import RouteError
from app.schemas.routing import Contract

ACCOUNT = re.compile(
    r"[\w.+%'-]+@[\w.-]+\.\w+|\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b",
    re.IGNORECASE,
)
REQUEST_ID = re.compile(r"\b[0-9a-f]{32}\b", re.IGNORECASE)
DAYS = re.compile(r"\b(\d+)\s*(?:дн\w*|день|дня|сут\w*|days?)\b", re.IGNORECASE)


RESTRICTED = re.compile(
    r"\b(?:удал\w*|сотри|очист\w*|измен\w*|поменя\w*|обнови\w*|выда\w*|назнач\w*|"
    r"(?:за|раз)?блокир\w*|сброс\w*|отзов\w*|деактивиру\w*|отключи\w*|"
    r"парол\w*|х[еэ]ш\w*|токен\w*|секрет\w*|координат\w*|"
    r"sql|delete|remove|drop|alter|insert|update|truncate|grant|revoke|block|ban|reset|"
    r"passwords?|hashes|tokens?|jwt|api_key|password_hash|refresh_token|access_token)\b",
    re.IGNORECASE,
)


class AdminQuestion(Contract):
    question: Annotated[
        str, StringConstraints(strip_whitespace=True, min_length=1, max_length=1000)
    ]


class AdminAnswer(Contract):
    status: Literal["ok", "clarify", "unavailable"]
    answer: str
    tool: str | None = None
    data: dict | None = None


class AdminState(TypedDict, total=False):
    question: str
    tool: str
    arguments: dict
    response: AdminAnswer


def unavailable():
    return {
        "response": AdminAnswer(
            status="unavailable", answer="Для такого запроса нет доступной операции чтения."
        )
    }


async def classify(state: AdminState, runtime: Runtime[AgentHarness]):
    sanitized = ACCOUNT.sub("[ACCOUNT]", state["question"])
    sanitized = REQUEST_ID.sub("[REQUEST_ID]", sanitized)
    if RESTRICTED.search(sanitized):
        return unavailable()
    name = await runtime.context.admin_choice(sanitized)
    if name == "unavailable":
        return unavailable()
    if name not in runtime.context.allowed_tools:
        raise RouteError("assistant_tool_forbidden", "Tool is not allowed", 403)
    return {"tool": name}


def clarify(message: str):
    return {"response": AdminAnswer(status="clarify", answer=message)}


def arguments(state: AdminState):
    name = state["tool"]
    question = state["question"]
    accounts = ACCOUNT.findall(question)
    requests = REQUEST_ID.findall(question)
    if name in {"get_user_profile", "get_user_trips"}:
        if len(accounts) != 1:
            return clarify("Укажите email или UUID одного пользователя.")
        return {"arguments": {"identifier": accounts[0]}}
    if accounts:
        return clarify("Уточните, нужен профиль пользователя или его последние поездки.")
    if name == "get_recent_errors":
        if len(requests) > 1 or (not requests and re.search(r"request[ _-]?id", question, re.I)):
            return clarify("Укажите один request_id из 32 шестнадцатеричных символов.")
        return {"arguments": {"request_id": requests[0].lower() if requests else None}}
    if requests:
        return clarify("Для поиска ошибки укажите request_id и попросите показать ошибку.")
    if name == "get_registrations":
        match = DAYS.search(question)
        if match:
            days = int(match[1])
        elif re.search(
            r"\b(?:последнюю |за )?недел[юи]\b|last week", question, re.I
        ) and not re.search(r"\d", question):
            days = 7
        elif re.search(r"за сутки|за последние сутки|last 24 hours", question, re.I):
            days = 1
        else:
            return clarify("Укажите период в днях, например «Регистрации за 7 дней».")
        if not 1 <= days <= 365:
            return clarify("Укажите период от 1 до 365 дней.")
        return {"arguments": {"days": days}}
    return {"arguments": {}}


async def execute(state: AdminState, runtime: Runtime[AgentHarness]):
    tool = state["tool"]
    result = await runtime.context.execute_tool(tool, state["arguments"])
    return {
        "response": AdminAnswer(
            status="ok", answer=result.summary(), tool=tool, data=result.model_dump(mode="json")
        )
    }


def build_admin_graph():
    builder = StateGraph(AdminState, context_schema=AgentHarness)
    builder.add_node("classify", classify)
    builder.add_node("arguments", arguments)
    builder.add_node("execute", execute)
    builder.add_edge(START, "classify")
    builder.add_conditional_edges(
        "classify", lambda state: END if "response" in state else "arguments"
    )
    builder.add_conditional_edges(
        "arguments", lambda state: END if "response" in state else "execute"
    )
    builder.add_edge("execute", END)
    return builder.compile(checkpointer=False)


admin_graph = build_admin_graph()
