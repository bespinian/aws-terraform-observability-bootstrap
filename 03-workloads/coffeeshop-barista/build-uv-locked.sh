#!/bin/bash
# https://docs.aws.amazon.com/powertools/python/latest/build_recipes/build-tools/#uv-with-lock-file-for-reproducible-builds
set -euo pipefail

echo "Building Lambda deployment package with locked dependencies..."

# Generate lock file for reproducible builds
echo "Generating lock file..."
uv lock

# Export to requirements.txt for Lambda (no dev dependencies, no hashes, no editable)
echo "Exporting dependencies..."
uv export --no-dev --no-hashes --no-editable -o requirements.txt

# Start from an empty build directory: files left over from an earlier build
# would otherwise end up in the package
echo "Creating build directory..."
rm -rf build/ lambda-deployment.zip
mkdir -p build/

# Install to build directory with Lambda-compatible wheels
# Using uvx pip to get full pip functionality including cross-platform builds
echo "Installing dependencies for Lambda runtime..."
uvx pip install \
    --platform manylinux2014_x86_64 \
    --only-binary=:all: \
    --python-version 3.13 \
    --target build/ \
    --upgrade \
    -r requirements.txt

# Copy application code
echo "Copying application code..."
cp -r coffeeshop_barista build/

# Create deployment package
echo "Creating zip package..."
cd build && zip -r ../lambda-deployment.zip . -x "*.pyc" -x "__pycache__/*" >/dev/null && cd ..

# Cleanup
echo "Cleaning up..."
rm requirements.txt

echo "Lambda deployment package created: lambda-deployment.zip"
echo "Package size: $(du -h lambda-deployment.zip | cut -f1)"