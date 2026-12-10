FROM python:3.14.11-slim-trixie

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY app.py .

# Compte sans privilège, désigné par son seul numéro.
USER 10001:10001
EXPOSE 8000
CMD ["python", "app.py"]
