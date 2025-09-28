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
RUN npm ci --only=production

# Copy the built application from the builder stage
COPY --from=builder /app/dist ./dist

# Force rebuild
RUN echo "Rebuilt on $(date)"

# Expose the port the app runs on
EXPOSE 3000

# Set the environment variable for the port (optional, defaults to 3000)
ENV PORT=3000

# Dummy comment to invalidate cache
# Override entrypoint
ENTRYPOINT []

# Command to run the application
CMD ["node", "dist/main.js"]