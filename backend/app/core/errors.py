"""Uniform error format shared with the Flutter client.

Every error response looks like:
    {"error": {"code": "INVALID_IMAGE", "message": "Invalid image format. ..."}}

The Flutter app switches on `code`; `message` is safe to show to the user.
Messages follow the alternate flows written in RSW3 Section 4.1.2.
"""

from enum import Enum

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException


class ErrorCode(str, Enum):  # str+Enum (not StrEnum) so Python 3.10 also works
    UNAUTHORIZED = "UNAUTHORIZED"
    INVALID_IMAGE = "INVALID_IMAGE"
    IMAGE_TOO_LARGE = "IMAGE_TOO_LARGE"
    PRODUCT_NOT_DETECTED = "PRODUCT_NOT_DETECTED"
    NOT_A_ROOM = "NOT_A_ROOM"
    INVALID_DIMENSIONS = "INVALID_DIMENSIONS"
    VALIDATION_ERROR = "VALIDATION_ERROR"
    NOT_FOUND = "NOT_FOUND"
    MODEL_UNAVAILABLE = "MODEL_UNAVAILABLE"
    STORAGE_ERROR = "STORAGE_ERROR"
    DATABASE_ERROR = "DATABASE_ERROR"
    INTERNAL_ERROR = "INTERNAL_ERROR"


DEFAULT_MESSAGES: dict[ErrorCode, str] = {
    ErrorCode.UNAUTHORIZED: "Your session has expired. Please log in again.",
    ErrorCode.INVALID_IMAGE: "Invalid image format. Please select a valid JPG or PNG file.",
    ErrorCode.IMAGE_TOO_LARGE: "The image is too large. Please choose a smaller photo.",
    ErrorCode.PRODUCT_NOT_DETECTED: "Could not detect furniture subject. Please crop closer to the product.",
    ErrorCode.NOT_A_ROOM: "This photo does not look like a room. Take a photo that shows the walls and the floor.",
    ErrorCode.INVALID_DIMENSIONS: "Please enter valid numeric room dimensions greater than 0 meters.",
    ErrorCode.VALIDATION_ERROR: "Some of the submitted data is invalid.",
    ErrorCode.NOT_FOUND: "The requested record was not found.",
    ErrorCode.MODEL_UNAVAILABLE: "AI analysis service unavailable. Please check your network and try again.",
    ErrorCode.STORAGE_ERROR: "Failed to save record. Please check your connection and retry.",
    ErrorCode.DATABASE_ERROR: "Failed to save record. Please check your connection and retry.",
    ErrorCode.INTERNAL_ERROR: "Something went wrong. Please try again.",
}


class AppError(Exception):
    """Raise this anywhere in the app to return a clean, typed error."""

    def __init__(self, code: ErrorCode, status_code: int, message: str | None = None) -> None:
        self.code = code
        self.status_code = status_code
        self.message = message or DEFAULT_MESSAGES[code]
        super().__init__(self.message)


def _body(code: ErrorCode, message: str) -> dict:
    return {"error": {"code": code.value, "message": message}}


def register_exception_handlers(app: FastAPI) -> None:
    @app.exception_handler(AppError)
    async def _app_error(_: Request, exc: AppError) -> JSONResponse:
        return JSONResponse(status_code=exc.status_code, content=_body(exc.code, exc.message))

    @app.exception_handler(RequestValidationError)
    async def _validation_error(_: Request, exc: RequestValidationError) -> JSONResponse:
        # Room dimensions get their own user-facing message (UD2 A1).
        fields = {str(loc) for err in exc.errors() for loc in err.get("loc", ())}
        texts = " ".join(str(err.get("msg", "")) for err in exc.errors())
        if fields & {"room_length_m", "room_width_m"} or "room_length_m" in texts:
            code = ErrorCode.INVALID_DIMENSIONS
        else:
            code = ErrorCode.VALIDATION_ERROR
        return JSONResponse(status_code=422, content=_body(code, DEFAULT_MESSAGES[code]))

    @app.exception_handler(StarletteHTTPException)
    async def _http_error(_: Request, exc: StarletteHTTPException) -> JSONResponse:
        code = {401: ErrorCode.UNAUTHORIZED, 404: ErrorCode.NOT_FOUND}.get(
            exc.status_code, ErrorCode.INTERNAL_ERROR
        )
        return JSONResponse(status_code=exc.status_code, content=_body(code, DEFAULT_MESSAGES[code]))
