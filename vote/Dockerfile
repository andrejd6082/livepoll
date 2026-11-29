FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
EXPOSE 8080
USER nobody
CMD ["gunicorn", "app:app", "-b", "0.0.0.0:8080", "--workers", "2", "--access-logfile", "-"]
