import json

import pytest

import handler


class FakeTable:
    """In-memory stand-in for a DynamoDB Table resource."""

    def __init__(self):
        self.items = {}

    def scan(self, Limit=100):
        return {"Items": list(self.items.values())[:Limit]}

    def put_item(self, Item):
        self.items[Item["id"]] = Item

    def get_item(self, Key):
        item = self.items.get(Key["id"])
        return {"Item": item} if item else {}

    def delete_item(self, Key):
        self.items.pop(Key["id"], None)


@pytest.fixture(autouse=True)
def fake_table(monkeypatch):
    table = FakeTable()
    monkeypatch.setattr(handler, "_table", table)
    return table


def call(route_key, body=None, path_params=None):
    event = {"routeKey": route_key, "body": json.dumps(body) if body is not None else None}
    if path_params:
        event["pathParameters"] = path_params
    resp = handler.lambda_handler(event, None)
    return resp["statusCode"], json.loads(resp["body"])


def test_health():
    status, body = call("GET /health")
    assert status == 200
    assert body["status"] == "ok"


def test_create_and_get_item():
    status, created = call("POST /items", {"name": "  hello  "})
    assert status == 201
    assert created["name"] == "hello"

    status, fetched = call("GET /items/{id}", path_params={"id": created["id"]})
    assert status == 200
    assert fetched == created


def test_list_items(fake_table):
    call("POST /items", {"name": "a"})
    call("POST /items", {"name": "b"})
    status, body = call("GET /items")
    assert status == 200
    assert len(body["items"]) == 2


@pytest.mark.parametrize("body", [{}, {"name": ""}, {"name": 42}, {"name": "x" * 201}, ["name"]])
def test_create_item_validation(body):
    status, _ = call("POST /items", body)
    assert status == 400


def test_create_item_invalid_json():
    resp = handler.lambda_handler({"routeKey": "POST /items", "body": "{not json"}, None)
    assert resp["statusCode"] == 400


def test_get_missing_item_returns_404():
    status, _ = call("GET /items/{id}", path_params={"id": "nope"})
    assert status == 404


def test_delete_item(fake_table):
    _, created = call("POST /items", {"name": "bye"})
    status, _ = call("DELETE /items/{id}", path_params={"id": created["id"]})
    assert status == 204
    assert created["id"] not in fake_table.items


def test_unknown_route():
    status, _ = call("PUT /nothing")
    assert status == 404


def test_unhandled_error_returns_500(monkeypatch, fake_table):
    def boom(**_kwargs):
        raise RuntimeError("dynamodb down")

    monkeypatch.setattr(fake_table, "scan", boom)
    status, body = call("GET /items")
    assert status == 500
    assert body == {"error": "internal error"}
