import json
from typing import TypeVar

import httpx
from langchain_core.exceptions import OutputParserException
from langchain_core.messages import HumanMessage, SystemMessage
from langchain_ollama import ChatOllama
from ollama import ResponseError
from pydantic import BaseModel

from app.core.config import Settings
from app.routing.route_planner import RouteError

Result = TypeVar("Result", bound=BaseModel)


class AssistantClient:
    def __init__(self, settings: Settings):
        self.model = settings.ollama_model
        self.chat = None
        if settings.ollama_base_url:
            self.chat = ChatOllama(
                model=self.model,
                base_url=settings.ollama_base_url.rstrip("/"),
                reasoning=False,
                client_kwargs={"timeout": httpx.Timeout(60, connect=3), "trust_env": False},
            )

    async def close(self) -> None:
        if self.chat is not None:
            await self.chat._async_client.close()
            self.chat._client.close()

    async def generate(
        self,
        prompt: str,
        payload: dict,
        result_type: type[Result],
        *,
        schema: dict | None = None,
        temperature: float = 0.1,
    ) -> Result:
        if self.chat is None:
            raise RouteError("assistant_unavailable", "Local Ollama is not configured", 503)
        chain = self.chat.with_structured_output(schema or result_type, method="json_schema")
        messages = [
            SystemMessage(content=prompt),
            HumanMessage(content=json.dumps(payload, ensure_ascii=False)),
        ]
        try:
            reply = await chain.ainvoke(
                messages,
                stream=False,
                options={"num_ctx": 4096, "num_predict": 600, "temperature": temperature},
            )
            return result_type.model_validate(reply)
        except (httpx.TimeoutException, TimeoutError) as error:
            raise RouteError("assistant_timeout", "Ollama did not answer in time", 504) from error
        except (httpx.HTTPError, ConnectionError, ResponseError) as error:
            raise RouteError(
                "assistant_unavailable", "Local Ollama or its model is unavailable", 503
            ) from error
        except (OutputParserException, KeyError, TypeError, ValueError) as error:
            raise RouteError(
                "assistant_invalid_reply", "Ollama returned an invalid answer", 502
            ) from error
