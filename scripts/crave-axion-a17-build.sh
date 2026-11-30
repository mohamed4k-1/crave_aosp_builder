#!/usr/bin/env bash
set -euo pipefail

# Runs inside Crave container to sync and build AxionOS A17 (lineage-24.0).
# Required env vars:
#   DEVICE_NAME, PRODUCT_NAME, BUILD_TYPE, AXION_VARIANT, AXION_MAINTAINER,
#   LOCAL_MANIFEST_B64 (or LOCAL_MANIFEST_CMD), BUILD_COMMAND, BUILD_USERNAME
# Optional env vars:
#   REMOVALS, PREBUILT_KERNEL_URL

if [[ -z "${LOCAL_MANIFEST_CMD:-}" ]] && [[ -n "${LOCAL_MANIFEST_B64:-}" ]]; then
    LOCAL_MANIFEST_CMD="$(printf '%s' "$LOCAL_MANIFEST_B64" | base64 -d)"
fi

echo "==> Cleaning local_manifests and requested removals..."
rm -rf .repo/local_manifests/ ${REMOVALS:-}

echo "==> Initializing AxionOS A17 (lineage-24.0)..."
repo init -u https://github.com/AxionAOSP/android.git -b lineage-24.0 --git-lfs --depth=1

echo "==> Setting up local_manifests..."
bash -c "$LOCAL_MANIFEST_CMD"

echo "==> Syncing sources..."
if [[ -f /usr/bin/resync ]]; then
    /usr/bin/resync
else
    /opt/crave/resync.sh
fi

# Configure device/xiaomi/gale/lineage_gale.mk for AxionOS A17 if present
GALE_MK="device/xiaomi/${PRODUCT_NAME}/lineage_${PRODUCT_NAME}.mk"
if [[ -f "$GALE_MK" ]]; then
    echo "==> Configuring $GALE_MK for AxionOS..."
    python3 - "$GALE_MK" "${AXION_MAINTAINER:-mohamed4k-1}" << 'PY'
import sys
from pathlib import Path

mk_path = Path(sys.argv[1])
maintainer = sys.argv[2]
content = mk_path.read_text(encoding="utf-8")
changed = False

if "TARGET_DISABLE_EPPE" not in content:
    target = "$(call inherit-product, vendor/lineage/config/common_full_phone.mk)"
    if target in content:
        content = content.replace(target, f"TARGET_DISABLE_EPPE := true\n{target}", 1)
        changed = True

if "AXION_PROCESSOR" not in content:
    content = content.rstrip() + (
        "\n\n# AxionOS Device Properties\n"
        "AXION_CAMERA_REAR_INFO := 50\n"
        "AXION_CAMERA_FRONT_INFO := 8\n"
        "AXION_PROCESSOR := MediaTek_Helio_G85\n"
        f"AXION_MAINTAINER := {maintainer}\n"
    )
    changed = True

if changed:
    mk_path.write_text(content, encoding="utf-8")
    print(f"Updated {mk_path} for AxionOS.")
PY
fi

# Optional prebuilt kernel archive (skips inline kernel build)
if [[ -n "${PREBUILT_KERNEL_URL:-}" ]]; then
    KERNEL_DIR="device/xiaomi/${DEVICE_NAME}-kernels/6.6"
    echo "==> Downloading prebuilt kernel from $PREBUILT_KERNEL_URL..."
    mkdir -p "$KERNEL_DIR"
    curl -fsSL -L -o /tmp/prebuilt_kernel.zip "$PREBUILT_KERNEL_URL"
    find "$KERNEL_DIR" -maxdepth 1 -type f ! -name "*.modules.load*" ! -name "*.modules.blocklist" ! -name ".gitignore" -delete
    unzip -o /tmp/prebuilt_kernel.zip -d "$KERNEL_DIR"
    rm -f /tmp/prebuilt_kernel.zip
    chmod -x "$KERNEL_DIR"/* || true
    export SKIP_KERNEL_BUILD=true
fi

export BUILD_USERNAME="${BUILD_USERNAME:-mohamed4k-1}"
export BUILD_HOSTNAME="crave"

echo "==> Sourcing build/envsetup.sh..."
set +u
# shellcheck source=/dev/null
source build/envsetup.sh

# Generate private signing keys once if not already present (needed for user builds)
if [[ ! -d vendor/lineage-priv/keys ]] || [[ -z "$(ls -A vendor/lineage-priv/keys 2>/dev/null)" ]]; then
    echo "==> Generating private signing keys (gk -s)..."
    gk -s
fi

echo "==> Configuring target: axion $PRODUCT_NAME $BUILD_TYPE $AXION_VARIANT"
axion "$PRODUCT_NAME" "$BUILD_TYPE" "$AXION_VARIANT"

echo "==> Running installclean and building: $BUILD_COMMAND"
make installclean
eval "$BUILD_COMMAND"
