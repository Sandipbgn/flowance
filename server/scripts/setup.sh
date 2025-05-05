#!/bin/bash

echo "Setting up Flowance backend deployment..."

# Make sure we're in the right directory
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"
cd $SCRIPT_DIR

# Check if Docker is installed
if ! command -v docker &> /dev/null
then
    echo "Docker is not installed. Installing Docker..."
    curl -fsSL https://get.docker.com -o get-docker.sh
    sudo sh get-docker.sh
    sudo usermod -aG docker $USER
    echo "Docker installed! You may need to log out and back in for group changes to take effect."
fi

# Create .env file if it doesn't exist
if [ ! -f .env ]; then
    echo "Creating .env file from template..."
    cp .env.example .env
    echo "Please edit the .env file with your actual credentials and settings."
    echo "Run this script again after editing the .env file."
    exit 0
fi

# Make scripts executable
chmod +x deploy.sh

# Setup a cron job for regular pulls (optional)
read -p "Do you want to set up automatic updates via cron? (y/n): " setup_cron
if [[ $setup_cron == "y" || $setup_cron == "Y" ]]; then
    # Remove existing cron job if any
    (crontab -l 2>/dev/null | grep -v "deploy.sh") | crontab -
    
    # Add new cron job to run every day at 2 AM
    (crontab -l 2>/dev/null; echo "0 2 * * * $SCRIPT_DIR/deploy.sh > $SCRIPT_DIR/deploy.log 2>&1") | crontab -
    echo "Cron job set up to run deployment script daily at 2 AM."
fi

echo "Setup complete! Run ./deploy.sh to deploy the application."