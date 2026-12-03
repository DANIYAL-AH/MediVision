"""One error format for the whole API, so the app can show clear messages (FR-41).

Every error looks like: {"detail": {"code": "access_denied", "message": "..."}}
"""
from fastapi import FastAPI, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException


def api_error(status_code: int, code: str, message: str) -> HTTPException:
    headers = {"WWW-Authenticate": "Bearer"} if status_code == 401 else None
    return HTTPException(status_code=status_code, detail={"code": code, "message": message}, headers=headers)


def access_denied() -> HTTPException:
    return api_error(403, "access_denied", "You do not have access to this information.")


def register_error_handlers(app: FastAPI) -> None:
    @app.exception_handler(RequestValidationError)
    async def validation_handler(_request: Request, exc: RequestValidationError):
        fields = [
            {"field": ".".join(str(p) for p in e["loc"][1:]), "message": e["msg"]} for e in exc.errors()
        ]
        return JSONResponse(
            status_code=422,
            content={"detail": {"code": "validation_error",
                                "message": "Some details are not valid.", "fields": fields}},
        )

    @app.exception_handler(StarletteHTTPException)  # also catches FastAPI's own 404 and 405 errors
    async def http_handler(_request: Request, exc: StarletteHTTPException):
        detail = exc.detail
        if not isinstance(detail, dict):
            detail = {"code": "error", "message": str(detail)}
        return JSONResponse(status_code=exc.status_code, content={"detail": detail}, headers=exc.headers)
