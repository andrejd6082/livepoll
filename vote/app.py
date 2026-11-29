import json
import os
import socket
import uuid

from flask import Flask, make_response, render_template, request
from redis import Redis

OPTION_A = os.getenv("OPTION_A", "Docker")
OPTION_B = os.getenv("OPTION_B", "Kubernetes")
REDIS_HOST = os.getenv("REDIS_HOST", "redis")
HOSTNAME = socket.gethostname()  # shows which container/pod/VM served the page

app = Flask(__name__)
redis = Redis(host=REDIS_HOST, port=6379, db=0, socket_timeout=5)


@app.route("/", methods=["GET", "POST"])
def index():
    voter_id = request.cookies.get("voter_id") or uuid.uuid4().hex[:16]
    vote = None

    if request.method == "POST":
        vote = request.form.get("vote")
        if vote in ("a", "b"):
            redis.rpush("votes", json.dumps({"voter_id": voter_id, "vote": vote}))

    resp = make_response(
        render_template("index.html", option_a=OPTION_A, option_b=OPTION_B,
                        hostname=HOSTNAME, vote=vote)
    )
    resp.set_cookie("voter_id", voter_id, max_age=60 * 60 * 24)
    return resp


@app.route("/healthz")
def healthz():
    redis.ping()
    return "ok"


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080, debug=True)
