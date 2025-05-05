#!/bin/bash

# Stop and remove any existing flowance container
docker stop flowance-backend || true
docker rm flowance-backend || true

# Pull the latest image
docker pull ${DOCKERHUB_USERNAME}/flowance-backend:latest

# Run the container with environment variables
docker run -d \
  --name flowance-backend \
  --restart unless-stopped \
  -p 3000:3000 \
  -e NODE_ENV="production" \
  -e PORT="3000" \
  -e DB_TYPE="postgres" \
  -e DB_HOST="${DB_HOST}" \
  -e DB_PORT="${DB_PORT}" \
  -e DB_USERNAME="${DB_USERNAME}" \
  -e DB_PASSWORD="${DB_PASSWORD}" \
  -e DB_NAME="${DB_NAME}" \
  -e JWT_SECRET="${JWT_SECRET}" \
  ${DOCKERHUB_USERNAME}/flowance-backend:latest

echo "Deployment completed!"