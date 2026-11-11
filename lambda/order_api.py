"""SATC order API (API Gateway -> Lambda).
GET  /api/health  : unauthenticated health check
POST /api/orders  : Cognito-authenticated; reserves stock in DynamoDB (conditional write,
                    so stock can never go negative) and queues the order on SQS for fulfilment.
"""
import json
import os
import time
import uuid

import boto3
from botocore.exceptions import ClientError

dynamodb = boto3.resource("dynamodb")
sqs = boto3.client("sqs")
INVENTORY = dynamodb.Table(os.environ["INVENTORY_TABLE"])
QUEUE_URL = os.environ["ORDER_QUEUE_URL"]
APP_ENV = os.environ.get("APP_ENV", "production")


def respond(code, body):
    return {"statusCode": code, "headers": {"Content-Type": "application/json"}, "body": json.dumps(body, default=str)}


def emf_metric(name, value):
    # CloudWatch Embedded Metric Format: a log line that becomes a custom metric
    print(json.dumps({
        "_aws": {"Timestamp": int(time.time() * 1000), "CloudWatchMetrics": [
            {"Namespace": "SATC/Orders", "Dimensions": [["Environment"]], "Metrics": [{"Name": name, "Unit": "Count"}]}]},
        "Environment": APP_ENV, name: value}))


def handler(event, context):
    if event.get("httpMethod") == "GET":
        return respond(200, {"status": "ok", "service": "order-api", "request_id": context.aws_request_id})

    try:
        body = json.loads(event.get("body") or "{}")
    except json.JSONDecodeError:
        return respond(400, {"error": "body must be valid JSON"})

    product_id, centre_id, qty = body.get("product_id"), body.get("centre_id"), body.get("qty")
    if not isinstance(product_id, str) or not isinstance(centre_id, str) or not isinstance(qty, int) or not 1 <= qty <= 100:
        return respond(400, {"error": "product_id (str), centre_id (str) and qty (int 1-100) are required"})

    claims = (event.get("requestContext", {}).get("authorizer") or {}).get("claims", {})
    try:
        INVENTORY.update_item(
            Key={"product_id": product_id, "centre_id": centre_id},
            UpdateExpression="SET stock = stock - :q, updated_at = :t",
            ConditionExpression="attribute_exists(product_id) AND stock >= :q",
            ExpressionAttributeValues={":q": qty, ":t": int(time.time())},
        )
    except ClientError as err:
        if err.response["Error"]["Code"] == "ConditionalCheckFailedException":
            emf_metric("OrdersRejectedNoStock", 1)
            return respond(409, {"error": "insufficient stock or unknown product"})
        raise

    order = {"order_id": str(uuid.uuid4()), "product_id": product_id, "centre_id": centre_id, "qty": qty,
             "customer": claims.get("email", "unknown"), "placed_at": int(time.time()),
             "simulate_failure": bool(body.get("simulate_failure", False))}
    sqs.send_message(QueueUrl=QUEUE_URL, MessageBody=json.dumps(order))
    emf_metric("OrdersPlaced", 1)
    return respond(201, {"message": "order accepted", "order_id": order["order_id"], "status": "QUEUED"})
