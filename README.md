# User Administration API

This repository contains the ongoing development of a RESTful user administration API.

## Local development

Requires Python 3.13, `uv`

```bash
uv sync --project . --group dev
uv run --project . fastapi dev app/main.py
```


Check `http://127.0.0.1:8000/health` and the API documentation at
`http://127.0.0.1:8000/docs`.
