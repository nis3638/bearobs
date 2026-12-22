#!/bin/bash

set -euo pipefail
source "$(dirname "$0")/common.sh"

assert_xcode_version

"$ROOT_DIR/scripts/tests/verify_ios_app_test.sh"
"$ROOT_DIR/scripts/tests/verify_ios_deployment_test.sh"
"$ROOT_DIR/scripts/tests/verify_ios_coverage_test.sh"
"$ROOT_DIR/scripts/ci/verify-ios-deployment.sh"

xcrun swift-format lint --strict --recursive \
    "$ROOT_DIR/Package.swift" \
    "$ROOT_DIR/BearObs" \
    "$ROOT_DIR/BearObsTests" \
    "$ROOT_DIR/BearObsUITests" \
    "$ROOT_DIR/BearObsIOSUITests" \
    "$ROOT_DIR/Spikes/M007GRDBFTS5/Package.swift" \
    "$ROOT_DIR/Spikes/M007GRDBFTS5/Sources" \
    "$ROOT_DIR/Spikes/M007GRDBFTS5/Tests" \
    "$ROOT_DIR/Spikes/M008Markdown/Package.swift" \
    "$ROOT_DIR/Spikes/M008Markdown/Sources" \
    "$ROOT_DIR/Spikes/M008Markdown/Tests" \
    "$ROOT_DIR/Spikes/M009AtomicWrite/Package.swift" \
    "$ROOT_DIR/Spikes/M009AtomicWrite/Sources" \
    "$ROOT_DIR/Spikes/M009AtomicWrite/Tests" \
    "$ROOT_DIR/Tools/JianguoyunWebDAVVerifier/Package.swift" \
    "$ROOT_DIR/Tools/JianguoyunWebDAVVerifier/Sources" \
    "$ROOT_DIR/Tools/JianguoyunWebDAVVerifier/Tests" \
    "$ROOT_DIR/scripts/fixtures/generate-golden-vault-assets.swift" \
    "$ROOT_DIR/scripts/fixtures/verify-golden-vault.swift" \
    "$ROOT_DIR/scripts/fixtures/verify-webdav-behavior.swift" \
    "$ROOT_DIR/scripts/fixtures/verify-webdav-fixture.swift"

xcrun swift test \
    --package-path "$ROOT_DIR/Tools/JianguoyunWebDAVVerifier" \
    --disable-automatic-resolution

xcrun swift \
    -module-cache-path "$ROOT_DIR/.build/SwiftModuleCache" \
    "$ROOT_DIR/scripts/fixtures/verify-golden-vault.swift"

xcrun swift \
    -module-cache-path "$ROOT_DIR/.build/SwiftModuleCache" \
    "$ROOT_DIR/scripts/fixtures/verify-webdav-fixture.swift"

xcrun swiftc \
    -parse-as-library \
    -module-cache-path "$ROOT_DIR/.build/SwiftModuleCache" \
    "$ROOT_DIR/BearObsTests/TestSupport/ControlledWebDAVFixture.swift" \
    "$ROOT_DIR/scripts/fixtures/verify-webdav-behavior.swift" \
    -o "$ROOT_DIR/.build/verify-webdav-behavior"

"$ROOT_DIR/.build/verify-webdav-behavior"

secret_pattern='(AKIA[0-9A-Z]{16}|github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9_]{20,}|xox[baprs]-[A-Za-z0-9-]{10,}|sk-[A-Za-z0-9]{20,}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----|[Aa]uthorization:[[:space:]]*(Basic|Bearer)[[:space:]]+[A-Za-z0-9._~+/-]{12,})'

if grep -RqIE \
    --exclude='Secrets.example.xcconfig' \
    --exclude-dir='.build' \
    --exclude-dir='.git' \
    --exclude-dir='node_modules' \
    --exclude-dir='dist' \
    --exclude-dir='coverage' \
    --exclude='check.sh' \
    "$secret_pattern" \
    "$ROOT_DIR"; then
    echo "Potential hard-coded secret detected." >&2
    exit 1
fi

history_secret_found=false
while IFS= read -r revision; do
    if git -C "$ROOT_DIR" grep -qIE \
        "$secret_pattern" \
        "$revision" \
        -- \
        . \
        ':(exclude)Config/Secrets.example.xcconfig' \
        ':(exclude)scripts/ci/check.sh'; then
        history_secret_found=true
        break
    fi
done < <(git -C "$ROOT_DIR" rev-list --all)

if [[ "$history_secret_found" == true ]]; then
    echo "Potential hard-coded secret detected in Git history." >&2
    exit 1
fi

if git -C "$ROOT_DIR" ls-files | grep -Eq '(^|/)xcuserdata/'; then
    echo "User-specific Xcode data must not be committed." >&2
    exit 1
fi
