"""Items API - a tiny serverless REST API used to demo the CI/CD pipeline.

Routes (API Gateway HTTP API, payload format 2.0):
  GET    /health          -> liveness + version info
  GET    /items           -> list items
  POST   /items           -> create an item  {"name": "..."}
  GET    /items/{id}      -> get one item
  DELETE /items/{id}      -> delete one item
"""

import json
import logging
import os
import time
import uuid

import boto3

LOG = logging.getLogger()
LOG.setLevel(os.environ.get("LOG_LEVEL", "INFO"))

TABLE_NAME = os.environ.get("TABLE_NAME", "")
APP_ENV = os.environ.get("APP_ENV", "local")
APP_VERSION = os.environ.get("APP_VERSION", "dev")

_table = None


def _get_table():
    """Lazily create the DynamoDB table handle (keeps cold start small, eases testing)."""
    global _table
    if _table is None:
        _table = boto3.resource("dynamodb").Table(TABLE_NAME)
    return _table


def _response(status, body):
    return {
        "statusCode": status,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(body, default=str),
    }


def _log(level, message, **fields):
    """Structured JSON logs -> easy to query with CloudWatch Logs Insights."""
    LOG.log(level, json.dumps({"message": message, "env": APP_ENV, **fields}))


def health(_event):
    return _response(200, {"status": "ok", "env": APP_ENV, "version": APP_VERSION})


def list_items(_event):
    result = _get_table().scan(Limit=100)
    return _response(200, {"items": result.get("Items", [])})


def create_item(event):
    try:
        payload = json.loads(event.get("body") or "{}")
    except json.JSONDecodeError:
        return _response(400, {"error": "body must be valid JSON"})

    name = payload.get("name") if isinstance(payload, dict) else None
    if not isinstance(name, str) or not name.strip() or len(name) > 200:
        return _response(400, {"error": "'name' is required (1-200 chars)"})

    item = {"id": str(uuid.uuid4()), "name": name.strip(), "created_at": int(time.time())}
    _get_table().put_item(Item=item)
    return _response(201, item)


def get_item(event):
    item_id = (event.get("pathParameters") or {}).get("id")
    result = _get_table().get_item(Key={"id": item_id})
    if "Item" not in result:
        return _response(404, {"error": "not found"})
    return _response(200, result["Item"])


def delete_item(event):
    item_id = (event.get("pathParameters") or {}).get("id")
    _get_table().delete_item(Key={"id": item_id})
    return _response(204, {})


ROUTES = {
    "GET /health": health,
    "GET /items": list_items,
    "POST /items": create_item,
    "GET /items/{id}": get_item,
    "DELETE /items/{id}": delete_item,
}


def lambda_handler(event, context):
    route_key = event.get("routeKey", "")
    request_id = getattr(context, "aws_request_id", "local")
    started = time.perf_counter()

    route = ROUTES.get(route_key)
    if route is None:
        response = _response(404, {"error": f"no route for {route_key}"})
    else:
        try:
            response = route(event)
        except Exception:  # noqa: BLE001 - last-resort guard, logged and alarmed on
            _log(logging.ERROR, "unhandled_error", route=route_key, request_id=request_id)
            LOG.exception("unhandled error")
            response = _response(500, {"error": "internal error"})

    _log(
        logging.INFO,
        "request",
        route=route_key,
        status=response["statusCode"],
        duration_ms=round((time.perf_counter() - started) * 1000, 2),
        request_id=request_id,
    )
    return response
