from fastapi import APIRouter, Query

from app.clients.geocoding import GeocodingClient

router = APIRouter()
client = GeocodingClient()


@router.get("/api/v1/geocoding/search")
async def search_address(
    q: str = Query(min_length=3, max_length=150),
    viewbox: str | None = Query(
        default=None,
        pattern=r"^-?\d+(\.\d+)?,-?\d+(\.\d+)?,-?\d+(\.\d+)?,-?\d+(\.\d+)?$",
    ),
):
    return await client.search(q, viewbox=viewbox)
