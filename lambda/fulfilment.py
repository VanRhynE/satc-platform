"""SATC fulfilment worker (SQS -> Lambda).
Processes queued orders. Messages with simulate_failure=true raise an error so that, after
3 failed receives, SQS moves them to the dead-letter queue (used to test the DLQ alarm).
"""
import json


def handler(event, context):
    failures = []
    for record in event["Records"]:
        try:
            order = json.loads(record["body"])
            if order.get("simulate_failure"):
                raise RuntimeError(f"simulated courier API failure for order {order.get('order_id')}")
            print(json.dumps({"level": "info", "msg": "order sent to courier", "order_id": order["order_id"],
                              "centre_id": order["centre_id"], "qty": order["qty"]}))
        except Exception as exc:  # report only this message as failed; the rest of the batch succeeds
            print(json.dumps({"level": "error", "msg": str(exc), "message_id": record["messageId"]}))
            failures.append({"itemIdentifier": record["messageId"]})
    return {"batchItemFailures": failures}
