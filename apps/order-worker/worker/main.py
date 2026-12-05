"""Order worker: consumes the orders queue and fulfills paid orders.

- Long-polls SQS; KEDA will scale replicas on queue depth (Phase 6).
- Handles SIGTERM gracefully: finishes the current batch before exiting, so a
  Spot interruption or scale-down never drops an order.
- Messages are deleted only after the DB update succeeds (at-least-once).
  The UPDATE ... WHERE status = 'PAID' makes reprocessing harmless (idempotent).
"""

import json
import os
import signal
import time

import boto3
import psycopg
from opentelemetry import context, propagate, trace
from prometheus_client import Counter, Histogram, start_http_server

from shopstack_common import get_logger, setup_logging

setup_logging()
log = get_logger("order-worker")
tracer = trace.get_tracer("order-worker")

DATABASE_URL = os.getenv("DATABASE_URL", "postgresql://shop:shop@localhost:5432/shop")
ORDERS_QUEUE_URL = os.getenv("ORDERS_QUEUE_URL", "")
ORDERS_QUEUE_NAME = os.getenv("ORDERS_QUEUE_NAME", "orders")
AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
METRICS_PORT = int(os.getenv("METRICS_PORT", "9100"))
WORK_SECONDS = float(os.getenv("WORK_SECONDS", "0.2"))  # simulated pick/pack time

PROCESSED = Counter("shopstack_orders_processed_total", "Orders processed by the worker", ["outcome"])
DURATION = Histogram("shopstack_order_processing_seconds", "Time to fulfill one order")

_stop = False


def _handle_sigterm(signum, _frame):
    global _stop
    log.info("shutdown signal received, finishing current batch", extra={"signal": signum})
    _stop = True


def _queue_url(sqs) -> str:
    if ORDERS_QUEUE_URL:
        return ORDERS_QUEUE_URL
    for attempt in range(30):
        try:
            return sqs.get_queue_url(QueueName=ORDERS_QUEUE_NAME)["QueueUrl"]
        except Exception as exc:  # noqa: BLE001
            log.warning("waiting for queue", extra={"attempt": attempt, "error": str(exc)})
            time.sleep(2)
    raise RuntimeError("orders queue not available")


def _connect() -> psycopg.Connection:
    for attempt in range(30):
        try:
            return psycopg.connect(DATABASE_URL, autocommit=True)
        except psycopg.OperationalError as exc:
            log.warning("waiting for database", extra={"attempt": attempt, "error": str(exc)})
            time.sleep(2)
    raise RuntimeError("database not available")


def _process(conn: psycopg.Connection, message: dict) -> None:
    # Continue the trace started in checkout
    carrier = {k: v["StringValue"] for k, v in message.get("MessageAttributes", {}).items() if "StringValue" in v}
    token = context.attach(propagate.extract(carrier))
    try:
        with tracer.start_as_current_span("fulfill_order"), DURATION.time():
            order_id = json.loads(message["Body"])["order_id"]
            time.sleep(WORK_SECONDS)
            cur = conn.execute(
                "UPDATE orders SET status = 'FULFILLED', updated_at = now() WHERE id = %s AND status = 'PAID'",
                (order_id,),
            )
            outcome = "fulfilled" if cur.rowcount == 1 else "skipped"
            PROCESSED.labels(outcome=outcome).inc()
            log.info("order processed", extra={"order_id": order_id, "outcome": outcome})
    finally:
        context.detach(token)


def main() -> None:
    signal.signal(signal.SIGTERM, _handle_sigterm)
    signal.signal(signal.SIGINT, _handle_sigterm)
    start_http_server(METRICS_PORT)

    sqs = boto3.client("sqs", region_name=AWS_REGION)
    queue_url = _queue_url(sqs)
    conn = _connect()
    log.info("worker started", extra={"queue_url": queue_url})

    while not _stop:
        resp = sqs.receive_message(
            QueueUrl=queue_url,
            MaxNumberOfMessages=10,
            WaitTimeSeconds=10,
            MessageAttributeNames=["All"],
        )
        for message in resp.get("Messages", []):
            try:
                if conn.closed:
                    conn = _connect()
                _process(conn, message)
                sqs.delete_message(QueueUrl=queue_url, ReceiptHandle=message["ReceiptHandle"])
            except Exception as exc:  # noqa: BLE001
                # Leave the message on the queue; it becomes visible again and is
                # retried. After maxReceiveCount it moves to the dead-letter queue.
                PROCESSED.labels(outcome="error").inc()
                log.error("failed to process message", extra={"error": str(exc)})

    conn.close()
    log.info("worker stopped cleanly")


if __name__ == "__main__":
    main()
