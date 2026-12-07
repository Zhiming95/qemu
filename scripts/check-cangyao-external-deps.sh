#!/usr/bin/env bash
#
# Account for Cangyao P3 models that deliberately require a host resource.
#
# This is a probe, not a device test: it never opens a host device or connects
# to a host socket.  An unset prerequisite produces an explicit TAP skip.  A
# prerequisite supplied by the caller but malformed or inaccessible is a hard
# failure, so a typo cannot be mistaken for successful P3 coverage.

set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CATALOG="${1:-$script_dir/cangyao-model-catalog.tsv}"

failures=0
case_number=0

tap_skip()
{
    local model=$1
    local prerequisite=$2

    case_number=$((case_number + 1))
    printf 'ok %d - external_dependency:%s:%s:probe # SKIP prerequisite not provided; probe not run\n' \
        "$case_number" "$model" "$prerequisite"
}

tap_pass()
{
    local model=$1
    local prerequisite=$2

    case_number=$((case_number + 1))
    printf 'ok %d - external_dependency:%s:%s:probe\n' \
        "$case_number" "$model" "$prerequisite"
}

tap_fail()
{
    local model=$1
    local prerequisite=$2
    local reason=$3

    case_number=$((case_number + 1))
    printf 'not ok %d - external_dependency:%s:%s:probe: %s\n' \
        "$case_number" "$model" "$prerequisite" "$reason"
    failures=$((failures + 1))
}

require_socket()
{
    local model=$1
    local prerequisite=$2
    local variable=$3
    local value=${!variable:-}

    if [[ -z $value ]]; then
        tap_skip "$model" "$prerequisite"
    elif [[ ! -S $value ]]; then
        tap_fail "$model" "$prerequisite" "${variable} is not a UNIX socket"
    else
        tap_pass "$model" "$prerequisite"
    fi
}

require_readable_char()
{
    local model=$1
    local prerequisite=$2
    local variable=$3
    local value=${!variable:-}

    if [[ -z $value ]]; then
        tap_skip "$model" "$prerequisite"
    elif [[ ! -c $value || ! -r $value ]]; then
        tap_fail "$model" "$prerequisite" "${variable} is not a readable character device"
    else
        tap_pass "$model" "$prerequisite"
    fi
}

require_private_directory()
{
    local model=$1
    local prerequisite=$2
    local variable=$3
    local value=${!variable:-}
    local mode owner

    if [[ -z $value ]]; then
        tap_skip "$model" "$prerequisite"
        return
    fi
    if [[ ! -d $value ]]; then
        tap_fail "$model" "$prerequisite" "${variable} is not a directory"
        return
    fi
    mode=$(stat -c '%a' -- "$value")
    owner=$(stat -c '%u' -- "$value")
    if [[ $mode != 700 || $owner != $(id -u) ]]; then
        tap_fail "$model" "$prerequisite" "${variable} must be caller-owned mode 0700"
    elif find "$value" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
        tap_fail "$model" "$prerequisite" "${variable} must be empty"
    else
        tap_pass "$model" "$prerequisite"
    fi
}

probe_model()
{
    local model=$1

    case $model in
    scsi-block|scsi-generic)
        require_readable_char "$model" sg_io CANGYAO_SG_IO_DEVICE
        ;;
    tpm-tis-device)
        require_socket "$model" tpm_socket CANGYAO_TPM_SOCKET
        ;;
    u2f-passthru)
        require_readable_char "$model" u2f_hidraw CANGYAO_U2F_HIDRAW
        ;;
    usb-host)
        require_readable_char "$model" usb_host_device CANGYAO_USB_HOST_DEVICE
        ;;
    vfio-pci|vfio-pci-nohotplug)
        require_readable_char "$model" vfio_group CANGYAO_VFIO_GROUP
        ;;
    vfio-user-pci)
        require_socket "$model" vfio_user_socket CANGYAO_VFIO_USER_SOCKET
        ;;
    vhost-user-*)
        require_socket "$model" vhost_user_socket CANGYAO_VHOST_USER_SOCKET
        ;;
    vhost-vdpa-*)
        require_readable_char "$model" vhost_vdpa_device CANGYAO_VHOST_VDPA_DEVICE
        ;;
    vhost-vsock-*)
        require_readable_char "$model" vhost_vsock_device CANGYAO_VHOST_VSOCK_DEVICE
        ;;
    vhost-scsi*)
        require_readable_char "$model" vhost_scsi_device CANGYAO_VHOST_SCSI_DEVICE
        ;;
    virtio-9p-*)
        require_private_directory "$model" private_9p_root CANGYAO_9P_ROOT
        ;;
    virtio-input-host-*)
        require_readable_char "$model" host_input_event CANGYAO_HOST_INPUT_EVENT
        ;;
    *)
        tap_fail "$model" catalog "no safe external prerequisite probe is defined"
        ;;
    esac
}

if [[ ! -f $CATALOG ]]; then
    printf 'error: catalog does not exist: %s\n' "$CATALOG" >&2
    exit 1
fi

if ! awk -F '\t' '
    NR > 2 && $2 == "external_dependency" {
        if ($8 !~ /^prerequisite:[^;]+; probe:[^;]+$/) {
            printf "error: external_dependency %s has no prerequisite/probe contract\\n", $1 > "/dev/stderr"
            failed = 1
        }
        if ($10 !~ ("^external_dependency:" $1 ":host-resource:probe:")) {
            printf "error: external_dependency %s has no exact evidence identity\\n", $1 > "/dev/stderr"
            failed = 1
        }
    }
    END { exit failed }
' "$CATALOG"; then
    exit 1
fi

mapfile -t external_models < <(
    awk -F '\t' 'NR > 2 && $2 == "external_dependency" { print $1 }' "$CATALOG")
if (( ${#external_models[@]} == 0 )); then
    printf 'error: catalog has no external_dependency models: %s\n' "$CATALOG" >&2
    exit 1
fi

printf 'TAP version 13\n'
printf '1..%d\n' "${#external_models[@]}"
for model in "${external_models[@]}"; do
    probe_model "$model"
done

if (( failures != 0 )); then
    exit 1
fi
