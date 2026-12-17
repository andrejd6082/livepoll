# Stage 1: install the Python packages into a virtualenv.
FROM python:3.12-alpine AS build
RUN python -m venv /venv
COPY requirements.txt .
RUN /venv/bin/pip install --no-cache-dir -r requirements.txt

# Stage 2: runtime image with only Python, the virtualenv and the app.
# pip, its cache and the build layer stay behind in stage 1.
FROM python:3.12-alpine
ENV PATH=/venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1
COPY --from=build /venv /venv
WORKDIR /app
COPY . .
EXPOSE 8080
USER nobody
CMD ["gunicorn", "app:app", "-b", "0.0.0.0:8080", "--workers", "2", "--access-logfile", "-"]
