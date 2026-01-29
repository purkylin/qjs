#!/bin/bash

# QuickJS XCFramework Build Script
# Builds QuickJS as an XCFramework for iOS, macOS, and tvOS (arm64 only)
# Note: libc disabled for all platforms to avoid App Store review issues

set -e  # Exit on error

# Configuration
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${PROJECT_DIR}/build_xcframework"
XCFRAMEWORK_OUTPUT="${PROJECT_DIR}/QuickJS.xcframework"

# Deployment targets
IOS_DEPLOYMENT_TARGET="17.0"
MACOS_DEPLOYMENT_TARGET="14.0"
TVOS_DEPLOYMENT_TARGET="17.0"

# Clean previous builds
echo "🧹 Cleaning previous builds..."
rm -rf "${BUILD_DIR}"
rm -rf "${XCFRAMEWORK_OUTPUT}"

# Create build directory
mkdir -p "${BUILD_DIR}"

# Function to build for iOS platforms
build_for_ios() {
    local PLATFORM=$1
    local SDK=$2
    local BUILD_PATH="${BUILD_DIR}/${PLATFORM}"
    
    echo "🔨 Building for ${PLATFORM}..."
    
    cmake -B "${BUILD_PATH}" \
        -G Xcode \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="${IOS_DEPLOYMENT_TARGET}" \
        -DCMAKE_OSX_ARCHITECTURES="arm64" \
        -DCMAKE_OSX_SYSROOT="${SDK}" \
        -DCMAKE_C_FLAGS="-Wno-error -Wno-shorten-64-to-32" \
        -DIOS=ON \
        -DBUILD_SHARED_LIBS=OFF \
        -DQJS_BUILD_LIBC=OFF \
        -DQJS_BUILD_EXAMPLES=OFF
    
    cmake --build "${BUILD_PATH}" --config Release --target qjs
}

# Function to build for tvOS platforms
build_for_tvos() {
    local PLATFORM=$1
    local SDK=$2
    local BUILD_PATH="${BUILD_DIR}/${PLATFORM}"
    
    echo "🔨 Building for ${PLATFORM}..."
    
    cmake -B "${BUILD_PATH}" \
        -G Xcode \
        -DCMAKE_SYSTEM_NAME=tvOS \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="${TVOS_DEPLOYMENT_TARGET}" \
        -DCMAKE_OSX_ARCHITECTURES="arm64" \
        -DCMAKE_OSX_SYSROOT="${SDK}" \
        -DCMAKE_C_FLAGS="-Wno-error -Wno-shorten-64-to-32" \
        -DIOS=ON \
        -DBUILD_SHARED_LIBS=OFF \
        -DQJS_BUILD_LIBC=OFF \
        -DQJS_BUILD_EXAMPLES=OFF
    
    cmake --build "${BUILD_PATH}" --config Release --target qjs
}

# Function to build for macOS
build_for_macos() {
    local BUILD_PATH="${BUILD_DIR}/macos"
    
    echo "🔨 Building for macOS (arm64)..."
    
    cmake -B "${BUILD_PATH}" \
        -G Xcode \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOS_DEPLOYMENT_TARGET}" \
        -DCMAKE_OSX_ARCHITECTURES="arm64" \
        -DCMAKE_C_FLAGS="-Wno-error -Wno-shorten-64-to-32" \
        -DBUILD_SHARED_LIBS=OFF \
        -DQJS_BUILD_LIBC=OFF \
        -DQJS_BUILD_EXAMPLES=OFF
    
    cmake --build "${BUILD_PATH}" --config Release --target qjs
}

echo "========================================="
echo "📱 Building for iOS..."
echo "========================================="
build_for_ios "iphoneos" "iphoneos"
build_for_ios "iphonesimulator" "iphonesimulator"

echo "========================================="
echo "🖥️  Building for macOS..."
echo "========================================="
build_for_macos

echo "========================================="
echo "📺 Building for tvOS..."
echo "========================================="
build_for_tvos "appletvos" "appletvos"
build_for_tvos "appletvsimulator" "appletvsimulator"

# Prepare headers (only quickjs.h, no libc header)
echo "========================================="
echo "📋 Preparing headers..."
echo "========================================="
HEADERS_DIR="${BUILD_DIR}/headers"
mkdir -p "${HEADERS_DIR}"
cp "${PROJECT_DIR}/quickjs.h" "${HEADERS_DIR}/"
cp "${PROJECT_DIR}/module.modulemap" "${HEADERS_DIR}/"

# Create XCFramework
echo "========================================="
echo "📦 Creating XCFramework..."
echo "========================================="

xcodebuild -create-xcframework \
    -library "${BUILD_DIR}/iphoneos/Release-iphoneos/libqjs.a" \
    -headers "${HEADERS_DIR}" \
    -library "${BUILD_DIR}/iphonesimulator/Release-iphonesimulator/libqjs.a" \
    -headers "${HEADERS_DIR}" \
    -library "${BUILD_DIR}/macos/Release/libqjs.a" \
    -headers "${HEADERS_DIR}" \
    -library "${BUILD_DIR}/appletvos/Release-appletvos/libqjs.a" \
    -headers "${HEADERS_DIR}" \
    -library "${BUILD_DIR}/appletvsimulator/Release-appletvsimulator/libqjs.a" \
    -headers "${HEADERS_DIR}" \
    -output "${XCFRAMEWORK_OUTPUT}"

echo ""
echo "========================================="
echo "✅ XCFramework created successfully!"
echo "========================================="
echo ""
echo "📍 Location: ${XCFRAMEWORK_OUTPUT}"
echo ""
echo "📋 Supported platforms (arm64 only):"
echo "   • iOS ${IOS_DEPLOYMENT_TARGET}+"
echo "   • iOS Simulator"
echo "   • macOS ${MACOS_DEPLOYMENT_TARGET}+"
echo "   • tvOS ${TVOS_DEPLOYMENT_TARGET}+"
echo "   • tvOS Simulator"
echo ""
echo "⚠️  Note: libc disabled for App Store compliance"
echo "🚀 Usage: import QuickJS"
