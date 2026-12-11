import json
import logging
import os
import re
import sys


class JsonLogFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        entry = {
            "severity": record.levelname,
            "message": record.getMessage(),
            "logger": record.name,
        }
        for field in (
            "event",
            "request_id",
            "method",
            "route",
            "status_code",
            "duration_ms",
            "release",
        ):
            value = getattr(record, field, None)
            if value is not None:
                entry[field] = value

        trace = getattr(record, "trace", None)
        project_id = os.getenv("GOOGLE_CLOUD_PROJECT")
        if trace and project_id:
            entry["logging.googleapis.com/trace"] = (
                f"projects/{project_id}/traces/{trace}"
            )
        return json.dumps(entry, separators=(",", ":"), ensure_ascii=False)


def configure_logging() -> logging.Logger:
    logger = logging.getLogger("user_administrator.api")
    logger.handlers.clear()
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonLogFormatter())
    logger.addHandler(handler)
    logger.setLevel(os.getenv("LOG_LEVEL", "INFO").upper())
    logger.propagate = False
    return logger


def trace_id_from_header(value: str | None) -> str | None:
    if value is None:
        return None
    match = re.match(r"^([0-9a-fA-F]{32})/", value)
    return match.group(1) if match else None
