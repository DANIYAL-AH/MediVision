"""Elderly API entry point. Run with: uvicorn app.main:app"""
from typing import Annotated

from fastapi import Depends, FastAPI, Request, status
from fastapi.responses import JSONResponse
from sqlalchemy import text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.database import get_db
from app.core.errors import register_error_handlers
from app.routers import account, caregiver, face, medicine, ocr, wallet

prod = settings.env == "prod"
app = FastAPI(
    title="Elderly API",
    version="1.0.0",
    docs_url=None if prod else "/docs",  # no public API docs in production
    redoc_url=None,
    openapi_url=None if prod else "/openapi.json",
)
register_error_handlers(app)


@app.middleware("http")
async def privacy_headers(request: Request, call_next):
    response = await call_next(request)
    response.headers["Cache-Control"] = response.headers.get("Cache-Control", "no-store")
    response.headers["X-Content-Type-Options"] = "nosniff"
    return response


for module in (account, caregiver, wallet, medicine, ocr, face):
    app.include_router(module.router)


@app.get("/health", tags=["system"])
def health(db: Annotated[Session, Depends(get_db)]):
    try:
        db.execute(text("SELECT 1"))
    except SQLAlchemyError:
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"status": "error", "database": "unavailable"},
        )
    return {"status": "ok", "database": "connected"}
