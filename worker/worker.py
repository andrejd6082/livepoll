"""Moves votes from the Redis queue into PostgreSQL.

One row per voter: voting again changes the vote instead of adding a new one.
"""
import json
import os
import time

import psycopg
from redis import Redis

REDIS_HOST = os.getenv("REDIS_HOST", "redis")
DB_HOST = os.getenv("DB_HOST", "db")
DB_USER = os.getenv("POSTGRES_USER", "livepoll")
DB_PASSWORD = os.getenv("POSTGRES_PASSWORD", "livepoll")
DB_NAME = os.getenv("POSTGRES_DB", "votes")


def connect_db():
    while True:
        try:
            conn = psycopg.connect(host=DB_HOST, user=DB_USER, password=DB_PASSWORD,
                                   dbname=DB_NAME, autocommit=True)
            conn.execute("""
                CREATE TABLE IF NOT EXISTS votes (
                    id   VARCHAR(255) PRIMARY KEY,
                    vote VARCHAR(255) NOT NULL
                )""")
            print("Connected to PostgreSQL", flush=True)
            return conn
        except psycopg.OperationalError:
            print("Waiting for PostgreSQL...", flush=True)
            time.sleep(1)


def main():
    redis = Redis(host=REDIS_HOST, port=6379, db=0)
    conn = connect_db()
    print("Worker started, waiting for votes", flush=True)

    while True:
        try:
            item = redis.blpop("votes", timeout=5)
            if item is None:
                continue
            data = json.loads(item[1])
            conn.execute(
                "INSERT INTO votes (id, vote) VALUES (%s, %s) "
                "ON CONFLICT (id) DO UPDATE SET vote = EXCLUDED.vote",
                (data["voter_id"], data["vote"]),
            )
            print(f"Processed vote for {data['vote']} from {data['voter_id']}", flush=True)
        except psycopg.OperationalError:
            # The vote is already out of the queue but not saved: put it back at the
            # front, so it is the next one processed and no vote is lost.
            redis.lpush("votes", item[1])
            print("Lost connection to PostgreSQL, vote put back, reconnecting", flush=True)
            time.sleep(1)
            conn = connect_db()


if __name__ == "__main__":
    main()
