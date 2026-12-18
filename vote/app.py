import json
import os
import socket
import uuid

from flask import Flask, make_response, render_template, request
from redis import Redis

OPTION_A = os.getenv("OPTION_A", "Docker")
OPTION_B = os.getenv("OPTION_B", "Kubernetes")
REDIS_HOST = os.getenv("REDIS_HOST", "redis")
# Where the "See live results" link points. Differs per environment
# (Compose, Kubernetes, VMs), so it comes from the environment.
# Unset: same host the voter used, port 8081 (works on a phone over Wi-Fi).
RESULT_URL = os.getenv("RESULT_URL", "")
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

    host = request.host.split(":")[0]
    result_url = RESULT_URL or f"{request.scheme}://{host}:8081"
    resp = make_response(
        render_template("index.html", option_a=OPTION_A, option_b=OPTION_B,
                        hostname=HOSTNAME, vote=vote,
                        result_url=result_url)
    )
    resp.set_cookie("voter_id", voter_id, max_age=60 * 60 * 24)
    return resp


@app.route("/healthz")
def healthz():
    redis.ping()
    return "ok"


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080, debug=True)
