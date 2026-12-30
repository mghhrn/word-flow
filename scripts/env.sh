# Shared by every build script. SwiftUI's macros do not compile here with the macOS 27 SDK.
set -euo pipefail
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export MACOSX_DEPLOYMENT_TARGET=26.0
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

TINYASR_REPO=https://github.com/dkaraush/tinyasr
TINYASR_COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
MODELS_REPO=https://huggingface.co/TelegramMessenger/TinyASR
MODELS_REVISION=0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239
