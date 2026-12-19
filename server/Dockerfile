# Use the official Node.js 20 Alpine image as the base image
FROM node:20-alpine AS builder

# Install build dependencies for native modules
RUN apk add --no-cache build-base python3

# Set the working directory inside the container
WORKDIR /app

# Copy package.json and package-lock.json to the working directory
COPY package*.json ./

# Install all dependencies (including dev dependencies for building)
RUN npm ci

# Copy the rest of the application code
COPY . .

# Build the NestJS application
RUN npm run build

# Use a new stage for the production image
FROM node:20-alpine AS runner

# Set the working directory inside the container
WORKDIR /app

# Copy package.json and package-lock.json to the working directory
COPY --from=builder /app/package*.json ./

# Install only production dependencies
RUN npm ci --omit=dev

# Copy the built application from the builder stage
COPY --from=builder /app/dist ./dist

# Expose the port the app runs on
EXPOSE 3000

# Set the environment variable for the port (optional, defaults to 3000)
ENV PORT=3000

ENTRYPOINT []

# Run as the unprivileged user that ships with the node image
USER node

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/').then(r=>process.exit(r.status<500?0:1)).catch(()=>process.exit(1))"

# Command to run the application
CMD ["node", "dist/main.js"]