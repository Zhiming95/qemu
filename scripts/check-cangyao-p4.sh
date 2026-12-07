#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)
workspace_root=$(cd "$qemu_root/.." && pwd)
qemu_bin=${1:-"$qemu_root/build/qemu-system-riscv64"}
opensbi_bin=${CANGYAO_OPENSBI:-"$workspace_root/opensbi/build/platform/generic/firmware/fw_dynamic.bin"}
uboot_bin=${CANGYAO_UBOOT:-"$workspace_root/u-boot/build/cangyao-p4/u-boot.bin"}
kernel_image=${CANGYAO_KERNEL:-"$workspace_root/linux/build/cangyao-p4/arch/riscv/boot/Image"}
linux_dtb=${CANGYAO_DTB:-"$workspace_root/linux/build/cangyao-p4/arch/riscv/boot/dts/cangyao/cangyao-rv64.dtb"}
linux_dts=${CANGYAO_DTS:-"$workspace_root/linux/arch/riscv/boot/dts/cangyao/cangyao-rv64.dts"}
p4_dtb_compat=${CANGYAO_P4_DTB_COMPAT:-0}
initrd_image=${CANGYAO_INITRD:-"$workspace_root/buildroot/build/cangyao-p4/images/rootfs.cpio.gz"}
ram_size=${CANGYAO_RAM:-4G}
uboot_delay=${CANGYAO_UBOOT_DELAY:-7}
timeout_limit=${CANGYAO_P4_TIMEOUT:-150s}
kernel_addr=${CANGYAO_KERNEL_ADDR:-0x90400000}
initrd_addr=${CANGYAO_INITRD_ADDR:-0x92200000}
bootargs=${CANGYAO_BOOTARGS:-"earlycon=uart8250,mmio,0xfd890000,115200n8 keep_bootcon console=ttyS0,115200"}
disabled_probe=${CANGYAO_P4_DISABLE_REQUIRED:-}
omit_aia_interrupt_marker=${CANGYAO_P4_OMIT_AIA_INTERRUPTS_MARKER:-0}
p4_extended_io=${CANGYAO_P4_EXTENDED_IO:-0}
p4_profile=${CANGYAO_P4_PROFILE:-}
p4_variant=${CANGYAO_P4_VARIANT:-}
p4_profile_disable=${CANGYAO_P4_PROFILE_DISABLE:-}
interrupt_mode=${CANGYAO_P4_INTERRUPT_MODE:-normal}
p4_extended_io_mode=${CANGYAO_P4_EXTENDED_IO_MODE:-normal}
p4_extended_io_disabled_backend=${CANGYAO_P4_EXTENDED_IO_DISABLE_BACKEND:-}
p4_extended_io_keep_media=${CANGYAO_P4_EXTENDED_IO_KEEP_MEDIA:-0}
spiflash_wave=${CANGYAO_SPIFLASH:-}
p4_extended_io_evidence_dir=${CANGYAO_P4_EXTENDED_IO_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-linux-port/p4-extended-io-runs"}
p4_evidence_dir=${CANGYAO_P4_EVIDENCE_DIR:-"$qemu_root/.omo/evidence/cangyao-linux-port/p4-runs"}
run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
p4_run_dir=
p4_run_dir_fd=
resource_journal_fd=
resource_journal_path=
resource_journal_flags=
resource_journal_finalized=0
resource_contract_finalized=0
p4_extended_io_run_dir=
boot_log=
audio_wav=
media_dir=
media_dir_canonical=
media_dir_identity=
media_cleanup_status=not-created
spiflash_media_dir=
spiflash_media_canonical=
spiflash_media_identity=
spiflash_media_cleanup_status=not-created
run_media_dir=
run_media_dir_canonical=
run_media_dir_identity=
run_media_dir_fd=
run_media_dir_flags=
run_media_cleanup_status=not-created
profile_media_dir=
profile_media_canonical=
profile_media_dev=
profile_media_inode=
profile_media_type=
profile_media_mode=
profile_media_dir_fd=
profile_media_dir_flags=
profile_media_socket_dir=
profile_media_lifecycle=
profile_qemu_stopped=1
profile_qemu_args=()
profile_vhost_helper_pid=
profile_vhost_helper_pid_final=
profile_vhost_helper_termination_requested=0
profile_vhost_helper_reaped=1
profile_vhost_listener_fd=
profile_vhost_listener_flags=
profile_vhost_listener_socket=
profile_vhost_listener_dev=
profile_vhost_listener_inode=
profile_vhost_listener_type=
profile_vhost_listener_mode=
profile_run_identity=
profile_qemu_pidfile=
ahci_disk=
sdhci0_disk=
usb_disk=
dwc2_disk=
nvme_disk=
ufs_disk=
vserial_socket=
vserial_capture=
vserial_nc_pid=
vserial_tx_fifo=
vserial_tx_fd=
vserial_feeder_pid=
vserial_feeder_stop=
vblk_disk=
usb2_disk=
qom_log=
qom_monitor_dir=
qom_monitor_dir_canonical=
qom_monitor_dir_identity=
qom_monitor_cleanup_status=not-created
qom_monitor_socket=
qom_qemu_pid=
p4_extended_io_stream_dir=
p4_extended_io_stream_canonical=
p4_extended_io_stream_identity=
p4_extended_io_stream_cleanup_status=not-created
p4_extended_io_stream_fifo=
p4_extended_io_network_log=
tablet_qmp_socket=
tablet_qmp_log=
tablet_qmp_feeder_pid=
qemu_pipeline_pid=
qemu_pid=
profile_qemu_pid=

profile_tsv_field()
{
    local field=$1

    [[ $field != *$'\t'* && $field != *$'\r'* && $field != *$'\n'* ]]
}

resource_journal_fsync()
{
    local fd=${1:-}

    [[ -n $fd ]] || return 0
    python3 - "$fd" <<'PY'
import os
import sys

os.fsync(int(sys.argv[1]))
PY
}

resource_stat_identity()
{
    local path=$1

    stat -Lc '%d|%i|%F|%a' -- "$path"
}

run_media_dir_fd_close()
{
    [[ -n $run_media_dir_fd ]] || return 0
    exec {run_media_dir_fd}<&-
}

resource_journal_record()
{
    local event=$1
    local children=$2
    local helper_pid=$3
    local outcome=$4
    local field now journal_dev journal_inode journal_type journal_mode
    local journal_fd_dev journal_fd_inode journal_fd_type journal_fd_mode
    local journal_identity journal_fd_identity run_dir_identity
    local run_dir_dev run_dir_inode run_dir_type run_dir_mode

    [[ -n $resource_journal_fd ]] || return 1
    [[ $resource_journal_finalized == 0 ]] || return 1
    [[ ! -L $resource_journal_path ]] || return 1
    now=$(date -u +%Y-%m-%dT%H:%M:%SZ) || return 1
    run_dir_identity=$(resource_stat_identity "/proc/$$/fd/$p4_run_dir_fd") || return 1
    IFS='|' read -r run_dir_dev run_dir_inode run_dir_type run_dir_mode \
        <<<"$run_dir_identity" || return 1
    journal_identity=$(resource_stat_identity "$resource_journal_path") || return 1
    IFS='|' read -r journal_dev journal_inode journal_type journal_mode \
        <<<"$journal_identity" || return 1
    journal_fd_identity=$(resource_stat_identity "/proc/$$/fd/$resource_journal_fd") || return 1
    IFS='|' read -r journal_fd_dev journal_fd_inode journal_fd_type journal_fd_mode \
        <<<"$journal_fd_identity" || return 1
    [[ $journal_dev == "$journal_fd_dev" &&
       $journal_inode == "$journal_fd_inode" &&
       $journal_type == "$journal_fd_type" &&
       $journal_mode == "$journal_fd_mode" ]] || return 1
    for field in "$event" "$run_id" "$now" "$$" "$p4_profile" "$p4_variant" \
        "$p4_run_dir_fd" "$run_dir_dev" "$run_dir_inode" "$run_dir_type" \
        "$run_dir_mode" "$resource_journal_fd" "$resource_journal_flags" \
        "$journal_dev" "$journal_inode" "$journal_type" "$journal_mode" \
        "${profile_media_dir_fd:--}" "${profile_media_dir_flags:--}" \
        "$profile_media_canonical" "$profile_media_dev" "$profile_media_inode" \
        "$profile_media_type" "$profile_media_mode" "$helper_pid" "$children" "$outcome"; do
        profile_tsv_field "$field" || return 1
    done
    for field in "$profile_vhost_listener_fd" "$profile_vhost_listener_flags" \
        "$profile_vhost_listener_socket" "$profile_vhost_listener_dev" \
        "$profile_vhost_listener_inode" "$profile_vhost_listener_type" \
        "$profile_vhost_listener_mode"; do
        profile_tsv_field "$field" || return 1
    done
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$event" "$run_id" "$now" "$$" "$p4_profile" "$p4_variant" \
        "$p4_run_dir_fd" "$run_dir_dev" "$run_dir_inode" "$run_dir_type" \
        "$run_dir_mode" "$resource_journal_fd" "$resource_journal_flags" \
        "$journal_dev" "$journal_inode" "$journal_type" "$journal_mode" \
        "${profile_media_dir_fd:--}" "${profile_media_dir_flags:--}" \
        "$profile_media_canonical" "$profile_media_dev" "$profile_media_inode" \
        "$profile_media_type" "$profile_media_mode" "$helper_pid" "$children" "$outcome" \
        "$profile_vhost_listener_fd" "$profile_vhost_listener_flags" \
        "$profile_vhost_listener_socket" "$profile_vhost_listener_dev" \
        "$profile_vhost_listener_inode" "$profile_vhost_listener_type" \
        "$profile_vhost_listener_mode" \
        >&"$resource_journal_fd" || return 1
    resource_journal_fsync "$resource_journal_fd"
}

profile_lifecycle_record()
{
    resource_journal_record "$@"
}

profile_media_children_metadata()
{
    local child metadata quoted
    local -a child_records=()

    [[ -n $profile_media_dir && -d $profile_media_dir && ! -L $profile_media_dir ]] || {
        printf '%s' '-'
        return 0
    }
    while IFS= read -r -d '' child; do
        metadata=$(stat -c '%n|%d|%i|%F|%a' -- "$child") || return 1
        printf -v quoted '%q' "$metadata"
        child_records+=("$quoted")
    done < <(find "$profile_media_dir" -mindepth 1 -maxdepth 1 -print0)
    if ((${#child_records[@]})); then
        local IFS=,
        printf '%s' "${child_records[*]}"
    else
        printf '%s' '-'
    fi
}

fail()
{
    printf 'Cangyao P4 verification failed: %s\n' "$*" >&2
    printf 'boot log: %s\n' "$boot_log" >&2
    exit 1
}

require_file()
{
    local path=$1
    local description=$2

    [[ -f $path ]] || fail "$description does not exist: $path"
}

require_tool()
{
    local tool=$1
    local package_hint=$2

    command -v "$tool" >/dev/null 2>&1 ||
        fail "required host utility '$tool' is unavailable; install $package_hint"
}

require_nc_unix()
{
    local nc_help

    nc_help=$(nc -h 2>&1 || true)
    [[ $nc_help == *-U* ]] ||
        fail "required host utility 'nc -U' is unavailable; install netcat-openbsd"
}

require_log()
{
    local pattern=$1
    local description=$2

    if [[ $pattern == CANGYAO_* ]]; then
        pattern="^${pattern}\\r?$"
    fi
    rg -q -- "$pattern" "$boot_log" || fail "missing $description"
}

resolve_profile_run_identity()
{
    local profile_matrix=$script_dir/cangyao-p4-profiles.tsv
    local -a matched_runs

    mapfile -t matched_runs < <(awk -F '\t' \
        -v profile="$p4_profile" -v variant="$p4_variant" \
        -v mode="$interrupt_mode" \
        '$1 !~ /^#/ && NF == 8 && $2 == profile && $3 == variant &&
         $6 == mode { print $1 }' "$profile_matrix")
    ((${#matched_runs[@]} == 1)) ||
        fail "profile run identity is not unique: $p4_profile/$p4_variant/$interrupt_mode"
    profile_run_identity=${matched_runs[0]}
}

emit_profile_claims()
{
    local profile_matrix=$script_dir/cangyao-p4-profiles.tsv
    local -a tokens

    mapfile -t tokens < <(awk -F '\t' -v run="$profile_run_identity" \
        '$1 !~ /^#/ && NF == 5 && $3 == run { print $1 }' "$profile_matrix")
    ((${#tokens[@]} > 0)) ||
        fail "redeeming profile run owns no model claims: $profile_run_identity"
    printf '%s\n' "${tokens[@]}" >>"$boot_log"
}

activate_profile_mouse()
{
    local handler_name query_response mouse_index

    case $p4_variant in
    pci-mouse|core-mouse) handler_name='QEMU Virtio Mouse' ;;
    usb-mouse) handler_name='QEMU HID Mouse' ;;
    *) fail "cannot select a mouse handler for input variant: $p4_variant" ;;
    esac

    query_response=$(
        {
            printf '%s\n' '{"execute":"qmp_capabilities"}'
            printf '%s\n' '{"execute":"query-mice"}'
        } | timeout 3 nc -U "$profile_qmp_socket" || true
    )
    printf '%s\n' "$query_response" >>"$p4_run_dir/profile-input-qmp.log"
    if ! mouse_index=$(printf '%s\n' "$query_response" |
        python3 -c '
import json
import sys

target = sys.argv[1]
matches = []
for line in sys.stdin:
    message = json.loads(line)
    result = message.get("return")
    if isinstance(result, list):
        matches.extend(mouse["index"] for mouse in result
                       if mouse.get("name") == target)
if len(matches) != 1:
    raise SystemExit(1)
print(matches[0])
' "$handler_name"); then
        fail "QMP query-mice did not uniquely identify handler: $handler_name"
    fi
    [[ $mouse_index =~ ^[0-9]+$ ]] ||
        fail "QMP query-mice returned an invalid index for handler: $handler_name"
    printf 'CANGYAO_HOST_PROFILE_MOUSE_HANDLER=%s index=%s\n' \
        "$handler_name" "$mouse_index" >>"$p4_run_dir/profile-input-qmp.log"
    printf '%s' "$mouse_index"
}

verify_audio_wav()
{
    local riff wave riff_hex data_hex b0 b1 b2 b3
    local header_riff_bytes header_data_bytes data_bytes file_bytes riff_bytes encoded

    [[ -f $audio_wav && ! -L $audio_wav ]] ||
        fail "virtio-sound WAV output is missing or not a regular file: $audio_wav"
    riff=$(dd if="$audio_wav" bs=1 count=4 status=none)
    wave=$(dd if="$audio_wav" bs=1 skip=8 count=4 status=none)
    [[ $riff == RIFF && $wave == WAVE ]] ||
        fail "virtio-sound output does not have a RIFF/WAVE header"
    file_bytes=$(stat -c %s "$audio_wav")
    ((file_bytes > 44)) ||
        fail "virtio-sound WAV contains no PCM payload: file=$file_bytes"
    data_bytes=$((file_bytes - 44))
    ((data_bytes % 4 == 0)) ||
        fail "virtio-sound WAV payload is not stereo S16 aligned: $data_bytes"
    riff_bytes=$((data_bytes + 36))
    riff_hex=$(od -An -tx1 -j4 -N4 "$audio_wav")
    read -r b0 b1 b2 b3 <<<"$riff_hex"
    [[ $b0 =~ ^[0-9a-f]{2}$ && $b1 =~ ^[0-9a-f]{2}$ &&
       $b2 =~ ^[0-9a-f]{2}$ && $b3 =~ ^[0-9a-f]{2}$ ]] ||
        fail "virtio-sound WAV RIFF length is malformed"
    header_riff_bytes=$((16#$b3$b2$b1$b0))
    data_hex=$(od -An -tx1 -j40 -N4 "$audio_wav")
    read -r b0 b1 b2 b3 <<<"$data_hex"
    [[ $b0 =~ ^[0-9a-f]{2}$ && $b1 =~ ^[0-9a-f]{2}$ &&
       $b2 =~ ^[0-9a-f]{2}$ && $b3 =~ ^[0-9a-f]{2}$ ]] ||
        fail "virtio-sound WAV data length is malformed"
    header_data_bytes=$((16#$b3$b2$b1$b0))
    if ((header_riff_bytes == 0 && header_data_bytes == 0)); then
        # QEMU keeps the WAV voice alive until process exit, so its normal
        # machine shutdown path can leave the two RIFF lengths unfinalized.
        # Complete those fields from the already-closed regular file before
        # validating and hashing the artifact.
        printf -v encoded '\\x%02x\\x%02x\\x%02x\\x%02x' \
            "$((riff_bytes & 255))" "$(((riff_bytes >> 8) & 255))" \
            "$(((riff_bytes >> 16) & 255))" "$(((riff_bytes >> 24) & 255))"
        printf '%b' "$encoded" |
            dd of="$audio_wav" bs=1 seek=4 conv=notrunc status=none
        printf -v encoded '\\x%02x\\x%02x\\x%02x\\x%02x' \
            "$((data_bytes & 255))" "$(((data_bytes >> 8) & 255))" \
            "$(((data_bytes >> 16) & 255))" "$(((data_bytes >> 24) & 255))"
        printf '%b' "$encoded" |
            dd of="$audio_wav" bs=1 seek=40 conv=notrunc status=none
        header_riff_bytes=$riff_bytes
        header_data_bytes=$data_bytes
    fi
    ((header_riff_bytes == riff_bytes)) ||
        fail "virtio-sound RIFF length mismatch: header=$header_riff_bytes file=$file_bytes"
    ((header_data_bytes == data_bytes)) ||
        fail "virtio-sound WAV length mismatch: header=$header_data_bytes file=$file_bytes"
    od -An -v -tu1 -j44 "$audio_wav" |
        awk '{ for (i = 1; i <= NF; i++) if ($i != 0) found = 1 }
             END { exit !found }' ||
        fail "virtio-sound WAV payload is empty or all zero"
    {
        printf 'CANGYAO_HOST_AUDIO_WAV_BYTES=%s\n' "$data_bytes"
        printf 'CANGYAO_HOST_AUDIO_WAV_NONZERO=1\n'
    } >>"$boot_log"
    sha256sum "$audio_wav" >"$audio_wav.sha256"
}

forbid_log()
{
    local pattern=$1
    local description=$2

    if rg -q -- "$pattern" "$boot_log"; then
        fail "$description"
    fi
}

[[ $bootargs != *$'\n'* && $bootargs != *$'\r'* ]] ||
    fail "CANGYAO_BOOTARGS must not contain CR or LF"
[[ $bootargs != *CANGYAO_* ]] ||
    fail "CANGYAO_BOOTARGS must not contain the reserved evidence prefix CANGYAO_"

require_aia_interrupt_delivery()
{
    #
    # The marker concatenates every APLIC/IMSIC /proc/interrupts line with ';'.
    # Locate the ttyS0 line by name rather than by position: the set and order
    # of AIA-backed interrupts changes as drivers are added.
    #
    awk '
        /CANGYAO_GUEST_PROBE_AIA_INTERRUPTS=/ {
            sub(/^.*CANGYAO_GUEST_PROBE_AIA_INTERRUPTS=/, "")
            count = split($0, lines, ";")
            for (line = 1; line <= count; line++) {
                if (lines[line] !~ /APLIC-MSI-d080000\.interrupt-controller/ ||
                    lines[line] !~ /ttyS0/) {
                    continue
                }
                split(lines[line], cpu, " ")
                for (field = 2; field <= 9; field++) {
                    if (cpu[field] ~ /^[0-9]+$/ && cpu[field] > 0) {
                        found = 1
                    }
                }
            }
        }
        END { exit !found }
    ' "$boot_log" || fail "missing positive APLIC/IMSIC guest interrupt-delivery marker"
}

cleanup_p4_extended_io_media()
{
    local current_identity media

    [[ -n $media_dir ]] || return 0
    if [[ $p4_extended_io_keep_media == 1 ]]; then
        media_cleanup_status='kept'
        return 0
    fi
    if [[ $media_dir != "$media_dir_canonical" ||
          -L $media_dir || ! -d $media_dir ]]; then
        media_cleanup_status='path-replaced'
        return 1
    fi
    current_identity=$(resource_stat_identity "$media_dir") || {
        media_cleanup_status='identity-unreadable'
        return 1
    }
    if [[ $current_identity != "$media_dir_identity" ]]; then
        media_cleanup_status='identity-changed'
        return 1
    fi
    for media in "$ahci_disk" "$sdhci0_disk" "$usb_disk" "$vblk_disk" "$usb2_disk"; do
        rm -f -- "$media" || {
            media_cleanup_status='remove-failed'
            return 1
        }
    done
    if ! rmdir -- "$media_dir" 2>/dev/null ||
       [[ -e $media_dir || -L $media_dir ]]; then
        media_cleanup_status='remove-failed'
        return 1
    fi
    media_cleanup_status='removed'
}

cleanup_spiflash_media()
{
    local current_identity

    [[ -n $spiflash_media_dir ]] || return 0
    if [[ $p4_extended_io_keep_media == 1 ]]; then
        spiflash_media_cleanup_status='kept'
        return 0
    fi
    if [[ $spiflash_media_dir != "$spiflash_media_canonical" ||
          -L $spiflash_media_dir || ! -d $spiflash_media_dir ]]; then
        spiflash_media_cleanup_status='path-replaced'
        return 1
    fi
    current_identity=$(resource_stat_identity "$spiflash_media_dir") || {
        spiflash_media_cleanup_status='identity-unreadable'
        return 1
    }
    if [[ $current_identity != "$spiflash_media_identity" ]]; then
        spiflash_media_cleanup_status='identity-changed'
        return 1
    fi
    rm -f -- "$spiflash_media_dir"/*.raw || {
        spiflash_media_cleanup_status='remove-failed'
        return 1
    }
    if ! rmdir -- "$spiflash_media_dir" 2>/dev/null ||
       [[ -e $spiflash_media_dir || -L $spiflash_media_dir ]]; then
        spiflash_media_cleanup_status='remove-failed'
        return 1
    fi
    spiflash_media_cleanup_status='removed'
}

cleanup_run_media()
{
    local current_identity

    if [[ $p4_extended_io == 1 && $p4_extended_io_keep_media == 1 ]]; then
        run_media_cleanup_status='kept'
        return
    fi
    if [[ -n ${run_media_dir:-} ]]; then
        if [[ $run_media_dir != "$run_media_dir_canonical" ||
              -L $run_media_dir || ! -d $run_media_dir ]]; then
            run_media_cleanup_status='path-replaced'
            run_media_dir_fd_close || true
            return 1
        fi
        current_identity=$(resource_stat_identity "$run_media_dir") || {
            run_media_cleanup_status='identity-unreadable'
            run_media_dir_fd_close || true
            return 1
        }
        if [[ $current_identity != "$run_media_dir_identity" ]]; then
            run_media_cleanup_status='identity-changed'
            run_media_dir_fd_close || true
            return 1
        fi
    fi
    if [[ -n $dwc2_disk ]]; then
        rm -f -- "$dwc2_disk"
    fi
    if [[ -n $nvme_disk ]]; then
        rm -f -- "$nvme_disk"
    fi
    if [[ -n $ufs_disk ]]; then
        rm -f -- "$ufs_disk"
    fi
    if [[ -n $vserial_nc_pid ]] && kill -0 "$vserial_nc_pid" 2>/dev/null; then
        kill -TERM "$vserial_nc_pid" 2>/dev/null || true
        wait "$vserial_nc_pid" 2>/dev/null || true
    fi
    vserial_nc_pid=
    if [[ -n $vserial_feeder_pid ]] && kill -0 "$vserial_feeder_pid" 2>/dev/null; then
        kill -TERM "$vserial_feeder_pid" 2>/dev/null || true
        wait "$vserial_feeder_pid" 2>/dev/null || true
    fi
    vserial_feeder_pid=
    if [[ -n $tablet_qmp_feeder_pid ]] &&
       kill -0 "$tablet_qmp_feeder_pid" 2>/dev/null; then
        kill -TERM "$tablet_qmp_feeder_pid" 2>/dev/null || true
        wait "$tablet_qmp_feeder_pid" 2>/dev/null || true
    fi
    tablet_qmp_feeder_pid=
    if [[ -n $vserial_tx_fd ]]; then
        exec {vserial_tx_fd}>&-
    fi
    if [[ -n $vserial_socket ]]; then
        rm -f -- "$vserial_socket"
    fi
    if [[ -n $tablet_qmp_socket ]]; then
        rm -f -- "$tablet_qmp_socket"
    fi
    if [[ -n $vserial_tx_fifo ]]; then
        rm -f -- "$vserial_tx_fifo"
    fi
    if [[ -n $vserial_feeder_stop ]]; then
        rm -f -- "$vserial_feeder_stop"
    fi
    if [[ -n ${run_media_dir:-} ]]; then
        if ! rmdir -- "$run_media_dir" 2>/dev/null ||
           [[ -e $run_media_dir || -L $run_media_dir ]]; then
            run_media_cleanup_status='remove-failed'
            run_media_dir_fd_close || true
            return 1
        fi
        run_media_cleanup_status='removed'
        run_media_dir_fd_close || {
            run_media_cleanup_status='fd-close-failed'
            return 1
        }
    fi
}

cleanup_qom_monitor()
{
    local current_identity

    [[ -n $qom_monitor_dir ]] || return 0
    [[ $qom_monitor_cleanup_status == removed ]] && return 0
    if [[ -n $qom_qemu_pid ]] && kill -0 "$qom_qemu_pid" 2>/dev/null; then
        kill -TERM "$qom_qemu_pid" 2>/dev/null || true
        wait "$qom_qemu_pid" 2>/dev/null || true
    fi
    qom_qemu_pid=
    if [[ -n $qom_monitor_socket ]]; then
        rm -f -- "$qom_monitor_socket"
    fi
    qom_monitor_socket=
    if [[ $qom_monitor_dir != "$qom_monitor_dir_canonical" ||
          -L $qom_monitor_dir || ! -d $qom_monitor_dir ]]; then
        qom_monitor_cleanup_status='path-replaced'
        return 1
    fi
    current_identity=$(resource_stat_identity "$qom_monitor_dir") || {
        qom_monitor_cleanup_status='identity-unreadable'
        return 1
    }
    if [[ $current_identity != "$qom_monitor_dir_identity" ]]; then
        qom_monitor_cleanup_status='identity-changed'
        return 1
    fi
    if ! rmdir -- "$qom_monitor_dir" 2>/dev/null ||
       [[ -e $qom_monitor_dir || -L $qom_monitor_dir ]]; then
        qom_monitor_cleanup_status='remove-failed'
        return 1
    fi
    qom_monitor_cleanup_status='removed'
}

cleanup_p4_extended_io_stream()
{
    local current_identity

    [[ -n $p4_extended_io_stream_dir ]] || return 0
    if [[ $p4_extended_io_keep_media == 1 ]]; then
        p4_extended_io_stream_cleanup_status='kept'
        return 0
    fi
    if [[ $p4_extended_io_stream_dir != "$p4_extended_io_stream_canonical" ||
          -L $p4_extended_io_stream_dir ||
          ! -d $p4_extended_io_stream_dir ]]; then
        p4_extended_io_stream_cleanup_status='path-replaced'
        return 1
    fi
    current_identity=$(resource_stat_identity "$p4_extended_io_stream_dir") || {
        p4_extended_io_stream_cleanup_status='identity-unreadable'
        return 1
    }
    if [[ $current_identity != "$p4_extended_io_stream_identity" ]]; then
        p4_extended_io_stream_cleanup_status='identity-changed'
        return 1
    fi
    if [[ -n $p4_extended_io_stream_fifo ]]; then
        rm -f -- "$p4_extended_io_stream_fifo" || {
            p4_extended_io_stream_cleanup_status='remove-failed'
            return 1
        }
    fi
    if ! rmdir -- "$p4_extended_io_stream_dir" 2>/dev/null ||
       [[ -e $p4_extended_io_stream_dir || -L $p4_extended_io_stream_dir ]]; then
        p4_extended_io_stream_cleanup_status='remove-failed'
        return 1
    fi
    p4_extended_io_stream_cleanup_status='removed'
}

cleanup_p4_extended_io_run()
{
    local cleanup_status=0

    cleanup_qom_monitor || cleanup_status=1
    cleanup_p4_extended_io_stream || cleanup_status=1
    cleanup_p4_extended_io_media || cleanup_status=1
    cleanup_run_media || cleanup_status=1
    return "$cleanup_status"
}

capture_xhci_qom_tree()
{
    local qemu_status nc_status attempt

    qom_log="$p4_extended_io_run_dir/qtree.log"
    qom_monitor_dir=$(mktemp -d "${TMPDIR:-/tmp}/cyp4io-mon.XXXXXX")
    qom_monitor_dir_canonical=$(readlink -f -- "$qom_monitor_dir")
    qom_monitor_dir_identity=$(resource_stat_identity "$qom_monitor_dir") ||
        fail 'could not stat QOM monitor directory'
    [[ $qom_monitor_dir == "$qom_monitor_dir_canonical" &&
       ! -L $qom_monitor_dir ]] ||
        fail 'QOM monitor directory failed path pinning'
    qom_monitor_cleanup_status=active
    qom_monitor_socket="$qom_monitor_dir/m"
    "$qemu_bin" -machine cangyao-rv64 -S -display none -serial none \
        -monitor "unix:$qom_monitor_socket,server,nowait" >"$qom_log.qemu" 2>&1 &
    qom_qemu_pid=$!
    for ((attempt = 0; attempt < 80; attempt++)); do
        [[ -S $qom_monitor_socket ]] && break
        sleep 0.1
    done
    [[ -S $qom_monitor_socket ]] || {
        cleanup_qom_monitor
        fail "QEMU did not create the QOM monitor socket"
    }
    set +e
    {
        printf 'info qtree\n'
        printf 'quit\n'
    } | nc -U "$qom_monitor_socket" >"$qom_log" 2>&1
    nc_status=${PIPESTATUS[1]}
    set -e
    if [[ $nc_status != 0 ]]; then
        cleanup_qom_monitor
        fail "nc -U could not query the QOM monitor; see $qom_log"
    fi
    set +e
    wait "$qom_qemu_pid"
    qemu_status=$?
    set -e
    qom_qemu_pid=
    cleanup_qom_monitor
    [[ $qemu_status == 0 ]] ||
        fail "QEMU QOM-monitor helper exited with status $qemu_status; see $qom_log.qemu"

    awk '
        /dev: qemu-xhci/ { in_xhci = 1; next }
        in_xhci && /addr = 01\.0/ { first_xhci = 1; next }
        first_xhci && /bus: usb-bus\.2/ { found = 1 }
        END { exit !found }
    ' "$qom_log" || fail "QOM tree did not prove first XHCI (00:01.0) uses usb-bus.2"
}

create_p4_extended_io_media()
{
    media_dir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-p4-io-media.XXXXXX")
    media_dir_canonical=$(readlink -f -- "$media_dir")
    media_dir_identity=$(resource_stat_identity "$media_dir") ||
        fail 'could not stat extended-I/O media directory'
    [[ $media_dir == "$media_dir_canonical" && ! -L $media_dir ]] ||
        fail 'extended-I/O media directory failed path pinning'
    media_cleanup_status=active
    ahci_disk="$media_dir/ahci.raw"
    sdhci0_disk="$media_dir/sdhci0.raw"
    usb_disk="$media_dir/usb.raw"
    vblk_disk="$media_dir/vblk.raw"
    usb2_disk="$media_dir/usb2.raw"
    for media in "$ahci_disk" "$sdhci0_disk" "$usb_disk" "$vblk_disk" "$usb2_disk"; do
        dd if=/dev/zero of="$media" bs=1M count=16 status=none
    done
}

start_vhost_helper_prebound()
{
    local helper=$1
    local socket_path=$2
    local block_path=$3
    local log_path=$4
    local metadata_path=$5
    local helper_help

    helper_help=$("$helper" --help 2>&1 || true)
    [[ $helper_help == *--fd* || $helper_help == *"-f"* ]] ||
        fail 'vhost-user-blk helper lacks inherited-fd listener support'
    python3 - "$helper" "$socket_path" "$block_path" "$metadata_path" >"$log_path" 2>&1 <<'PY' &
import os
import socket
import sys

helper, socket_path, block_path, metadata_path = sys.argv[1:]
if os.path.lexists(socket_path):
    raise SystemExit("refusing to replace existing vhost socket")
listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
listener.bind(socket_path)
os.chmod(socket_path, 0o600)
listener.listen(1)
os.set_inheritable(listener.fileno(), True)
flags = 0
with open(f"/proc/self/fdinfo/{listener.fileno()}", encoding="ascii") as fdinfo:
    for line in fdinfo:
        if line.startswith("flags:"):
            flags = line.split()[1]
            break
temporary = metadata_path + ".tmp"
with open(temporary, "x", encoding="ascii") as metadata:
    metadata.write(f"{listener.fileno()}\t{flags}\n")
os.replace(temporary, metadata_path)
os.execv(helper, [helper, "--fd", str(listener.fileno()),
                  "--blk-file", block_path])
PY
    profile_vhost_helper_pid=$!
}

profile_pid_is_owned_qemu()
{
    local pid=$1 ancestor expected_exe actual_exe attempt

    [[ $pid =~ ^[0-9]+$ && $pid != 0 ]] || return 1
    expected_exe=$(readlink -f -- "$qemu_bin") || return 1
    actual_exe=$(readlink -f -- "/proc/$pid/exe") || return 1
    [[ $actual_exe == "$expected_exe" ]] || return 1
    ancestor=$pid
    for ((attempt = 0; attempt < 32; attempt++)); do
        [[ $ancestor == "$$" ]] && return 0
        ancestor=$(awk '$1 == "PPid:" { print $2 }' "/proc/$ancestor/status" 2>/dev/null) || return 1
        [[ -n $ancestor && $ancestor != 1 ]] || return 1
    done
    return 1
}

profile_pid_is_owned_helper()
{
    local pid=$1 parent

    [[ $pid =~ ^[0-9]+$ && $pid != 0 ]] || return 1
    parent=$(awk '$1 == "PPid:" { print $2 }' "/proc/$pid/status" 2>/dev/null) || return 1
    [[ $parent == "$$" ]]
}

stop_profile_qemu()
{
    local pid=$profile_qemu_pid attempt

    if [[ -z $pid && -n $profile_qemu_pidfile && -r $profile_qemu_pidfile ]]; then
        pid=$(<"$profile_qemu_pidfile")
    fi
    if [[ -n $pid ]] && kill -0 "$pid" 2>/dev/null; then
        profile_pid_is_owned_qemu "$pid" || return 1
        kill -TERM "$pid" 2>/dev/null || return 1
        for ((attempt = 0; attempt < 100; attempt++)); do
            kill -0 "$pid" 2>/dev/null || break
            sleep .05
        done
        if kill -0 "$pid" 2>/dev/null; then
            kill -KILL "$pid" 2>/dev/null || return 1
            kill -0 "$pid" 2>/dev/null && return 1
        fi
    elif [[ -n $qemu_pipeline_pid ]] && kill -0 "$qemu_pipeline_pid" 2>/dev/null; then
        return 1
    fi
    if [[ -n $qemu_pipeline_pid ]] && kill -0 "$qemu_pipeline_pid" 2>/dev/null; then
        kill -TERM "$qemu_pipeline_pid" 2>/dev/null || return 1
        wait "$qemu_pipeline_pid" 2>/dev/null || true
    fi
    return 0
}

cleanup_profile_external()
{
    local helper_pid=$profile_vhost_helper_pid
    local cleanup_status=0
    local helper_reap_status=
    local attempt
    local children=- outcome=allocated
    local current_path current_identity current_dev current_inode current_type current_mode

    profile_vhost_helper_pid_final=$helper_pid

    profile_qemu_stopped=0
    if ! stop_profile_qemu; then
        outcome=qemu-not-stopped
        cleanup_status=1
    else
        profile_qemu_stopped=1
    fi
    if [[ -n $helper_pid ]]; then
        profile_vhost_helper_termination_requested=0
        if kill -TERM "$helper_pid" 2>/dev/null; then
            profile_vhost_helper_termination_requested=1
        elif kill -0 "$helper_pid" 2>/dev/null; then
            cleanup_status=1
            outcome='helper-term-failed'
        fi
        for ((attempt = 0; attempt < 100; attempt++)); do
            kill -0 "$helper_pid" 2>/dev/null || break
            sleep .05
        done
        if kill -0 "$helper_pid" 2>/dev/null; then
            if kill -KILL "$helper_pid" 2>/dev/null; then
                profile_vhost_helper_termination_requested=1
            else
                cleanup_status=1
                outcome='helper-kill-failed'
            fi
        fi
        if wait "$helper_pid" 2>/dev/null; then
            helper_reap_status=0
        else
            helper_reap_status=$?
            case $helper_reap_status in
            0)
                ;;
            137|143)
                if ((profile_vhost_helper_termination_requested == 0)); then
                    cleanup_status=1
                    outcome='helper-reap-failed'
                fi
                ;;
            *)
                cleanup_status=1
                outcome='helper-reap-failed'
                ;;
            esac
        fi
        [[ $helper_reap_status != 127 ]] && profile_vhost_helper_reaped=1
        profile_vhost_helper_pid=
    fi
    if ((cleanup_status == 0)) && [[ -n $profile_media_dir && -n $profile_media_canonical ]]; then
        if [[ $profile_media_dir != "$profile_media_canonical" ||
              -L $profile_media_dir || ! -d $profile_media_dir ]]; then
            outcome='path-replaced'
            cleanup_status=1
        else
            current_path=$(readlink -f -- "$profile_media_dir") || cleanup_status=1
            if [[ $current_path != "$profile_media_canonical" ]]; then
                outcome='path-replaced'
                cleanup_status=1
            fi
            if ((cleanup_status == 0)); then
                current_identity=$(resource_stat_identity "$profile_media_dir") || cleanup_status=1
                IFS='|' read -r current_dev current_inode current_type current_mode \
                    <<<"$current_identity" || cleanup_status=1
                if [[ $current_dev != "$profile_media_dev" ||
                      $current_inode != "$profile_media_inode" ||
                      $current_type != "$profile_media_type" ||
                      $current_mode != "$profile_media_mode" ]]; then
                    outcome=identity-changed
                    cleanup_status=1
                fi
            fi
            if ((cleanup_status == 0)); then
                children=$(profile_media_children_metadata) || {
                    children=-
                    cleanup_status=1
                    outcome='children-metadata-failed'
                }
            fi
            if ((cleanup_status == 0)); then
                profile_lifecycle_record cleanup_pre "$children" "${helper_pid:--}" pending || {
                    cleanup_status=1
                    outcome=lifecycle-record-failed
                }
            fi
            if ((cleanup_status == 0)); then
                rm -rf -- "$profile_media_dir" || {
                    cleanup_status=1
                    outcome=remove-failed
                }
                [[ ! -e $profile_media_dir && ! -L $profile_media_dir ]] || {
                    cleanup_status=1
                    outcome=remove-failed
                }
                if ((cleanup_status == 0)); then
                    outcome=removed
                fi
            fi
        fi
    fi
    if [[ -n $profile_media_dir_fd ]]; then
        exec {profile_media_dir_fd}<&-
        profile_media_dir_fd=
    fi
    profile_lifecycle_record cleanup_post "$children" "${helper_pid:--}" \
        "$outcome${helper_reap_status:+:helper_status=$helper_reap_status}" || cleanup_status=1
    return "$cleanup_status"
}

resource_hash_or_dash()
{
    local path=$1

    if [[ -f $path && ! -L $path ]]; then
        sha256sum -- "$path" | awk '{ print $1 }'
    else
        printf '%s' '-'
    fi
}

resource_fsync_path()
{
    python3 - "$1" <<'PY'
import os
import sys

fd = os.open(sys.argv[1], os.O_RDONLY)
try:
    os.fsync(fd)
finally:
    os.close(fd)
PY
}

resource_write_final_contract()
{
    local original_status=$1
    local cleanup_status=$2
    local final_record final_sidecar final_manifest manifest_checksum
    local journal_hash boot_hash provenance_hash record_hash
    local final_journal_fd final_journal_flags
    local artifact artifact_name
    local status=0

    [[ $resource_contract_finalized == 0 && -n $p4_run_dir &&
       -n $resource_journal_fd ]] || return 0
    set +e
    final_journal_fd=$resource_journal_fd
    final_journal_flags=$resource_journal_flags
    resource_journal_record final - "${profile_vhost_helper_pid_final:--}" \
        "original_status=$original_status;cleanup_status=$cleanup_status" || status=1
    if [[ $resource_journal_finalized == 0 && $status == 0 ]]; then
        resource_journal_finalized=1
    fi
    resource_journal_fsync "$resource_journal_fd" || status=1
    if [[ $profile_vhost_helper_reaped != 1 ]]; then
        status=1
    fi
    if [[ -n $resource_journal_fd ]]; then
        exec {resource_journal_fd}>&- || status=1
        resource_journal_fd=
    fi
    journal_hash=$(resource_hash_or_dash "$resource_journal_path") || {
        journal_hash=-
        status=1
    }
    boot_hash=$(resource_hash_or_dash "$boot_log") || {
        boot_hash=-
        status=1
    }
    provenance_hash=$(resource_hash_or_dash "$boot_log.provenance") || {
        provenance_hash=-
        status=1
    }
    if [[ $original_status == 0 &&
          ( $journal_hash == - || $boot_hash == - || $provenance_hash == - ) ]]; then
        status=1
    fi
    final_record="$p4_run_dir/resource-final-record.tsv"
    final_sidecar="$p4_run_dir/resource-final-record.tsv.provenance"
    final_manifest="$p4_run_dir/resource-manifest.tsv"
    {
        printf '# cangyao-f4-resource-final-v1\n'
        printf 'run_id\t%s\n' "$run_id"
        printf 'run_identity\t%s\n' "${profile_run_identity:-$run_id}"
        printf 'profile\t%s\n' "$p4_profile"
        printf 'variant\t%s\n' "$p4_variant"
        printf 'original_status\t%s\n' "$original_status"
        printf 'cleanup_status\t%s\n' "$cleanup_status"
        printf 'journal_path\t%s\n' "$resource_journal_path"
        printf 'journal_sha256\t%s\n' "$journal_hash"
        printf 'boot_log_sha256\t%s\n' "$boot_hash"
        printf 'boot_log_provenance_sha256\t%s\n' "$provenance_hash"
        printf 'run_dir_fd\t%s\n' "$p4_run_dir_fd"
        printf 'journal_fd\t%s\n' "$final_journal_fd"
        printf 'journal_flags\t%s\n' "$final_journal_flags"
        printf 'spiflash_media_dir\t%s\n' "${spiflash_media_dir:--}"
        printf 'spiflash_media_cleanup\t%s\n' "$spiflash_media_cleanup_status"
        printf 'extended_media_dir\t%s\n' "${media_dir:--}"
        printf 'extended_media_cleanup\t%s\n' "$media_cleanup_status"
        printf 'qom_monitor_dir\t%s\n' "${qom_monitor_dir:--}"
        printf 'qom_monitor_cleanup\t%s\n' "$qom_monitor_cleanup_status"
        printf 'extended_stream_dir\t%s\n' "${p4_extended_io_stream_dir:--}"
        printf 'extended_stream_cleanup\t%s\n' "$p4_extended_io_stream_cleanup_status"
        printf 'run_media_dir\t%s\n' "$run_media_dir"
        printf 'run_media_dir_fd\t%s\n' "$run_media_dir_fd"
        printf 'run_media_dir_flags\t%s\n' "$run_media_dir_flags"
        printf 'run_media_cleanup\t%s\n' "$run_media_cleanup_status"
        printf 'helper_pid\t%s\n' "${profile_vhost_helper_pid_final:--}"
        printf 'listener_fd\t%s\n' "${profile_vhost_listener_fd:--}"
        printf 'listener_flags\t%s\n' "${profile_vhost_listener_flags:--}"
        printf 'listener_socket\t%s\n' "${profile_vhost_listener_socket:--}"
        printf 'listener_dev\t%s\n' "${profile_vhost_listener_dev:--}"
        printf 'listener_inode\t%s\n' "${profile_vhost_listener_inode:--}"
        printf 'listener_type\t%s\n' "${profile_vhost_listener_type:--}"
        printf 'listener_mode\t%s\n' "${profile_vhost_listener_mode:--}"
    } >"$final_record" || status=1
    resource_fsync_path "$final_record" || status=1
    record_hash=$(resource_hash_or_dash "$final_record") || {
        record_hash=-
        status=1
    }
    {
        printf '# cangyao-f4-resource-sidecar-v1\n'
        printf 'run_identity\t%s\n' "${profile_run_identity:-$run_id}"
        printf 'record_sha256\t%s\n' "$record_hash"
        printf 'journal_sha256\t%s\n' "$journal_hash"
        printf 'boot_log_sha256\t%s\n' "$boot_hash"
        printf 'boot_log_provenance_sha256\t%s\n' "$provenance_hash"
        printf 'original_status\t%s\n' "$original_status"
        printf 'cleanup_status\t%s\n' "$cleanup_status"
    } >"$final_sidecar" || status=1
    resource_fsync_path "$final_sidecar" || status=1
    {
        printf '# cangyao-f4-resource-manifest-v1\n'
        printf 'artifact\tsha256\n'
        while IFS= read -r -d '' artifact; do
            artifact_name=${artifact#"$p4_run_dir"/}
            case $artifact_name in
            resource-manifest.tsv|resource-manifest.tsv.sha256) continue ;;
            esac
            printf '%s\t%s\n' "$artifact_name" \
                "$(resource_hash_or_dash "$artifact")"
        done < <(find "$p4_run_dir" -maxdepth 1 -type f -print0 | sort -z)
    } >"$final_manifest" || status=1
    resource_fsync_path "$final_manifest" || status=1
    manifest_checksum="$final_manifest.sha256"
    sha256sum -- "$final_manifest" >"$manifest_checksum" || status=1
    resource_fsync_path "$manifest_checksum" || status=1
    chmod 400 -- "$final_record" "$final_sidecar" "$final_manifest" \
        "$manifest_checksum" || status=1
    resource_contract_finalized=1
    set -e
    return "$status"
}

# One chained EXIT trap, armed before the first mktemp: later `trap ... EXIT`
# calls would overwrite it, and arming it only after the extended-I/O block
# would leak run dirs on early failures.  The dispatcher runs every relevant
# cleanup exactly once.
cangyao_p4_exit_cleanup()
{
    local original_status=$? cleanup_status=0
    if [[ -n $p4_profile && $p4_profile != baseline ]]; then
        cleanup_profile_external || cleanup_status=1
    fi
    if [[ $profile_qemu_stopped != 1 && -n $p4_profile && $p4_profile != baseline ]]; then
        cleanup_status=1
    elif [[ $p4_extended_io == 1 ]]; then
        cleanup_p4_extended_io_run || cleanup_status=1
    else
        cleanup_run_media || cleanup_status=1
    fi
    if ((cleanup_status != 0 && original_status == 0)); then
        original_status=1
    fi
    cleanup_spiflash_media || cleanup_status=1
    resource_write_final_contract "$original_status" "$cleanup_status" || cleanup_status=1
    if [[ -n $resource_journal_fd ]]; then
        exec {resource_journal_fd}>&-
        resource_journal_fd=
    fi
    if [[ -n $p4_run_dir_fd ]]; then
        exec {p4_run_dir_fd}<&-
        p4_run_dir_fd=
    fi
    if ((cleanup_status != 0 && original_status == 0)); then
        original_status=1
    fi
    exit "$original_status"
}
trap cangyao_p4_exit_cleanup EXIT
# Route fatal signals through the EXIT path so outer `timeout` wrappers or
# Ctrl-C still release the temp trees instead of leaking them.
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$p4_evidence_dir"
p4_run_dir=$(mktemp -d "$p4_evidence_dir/${run_id}.XXXXXX")
boot_log="$p4_run_dir/boot.log"
audio_wav="$p4_run_dir/virtio-sound-output.wav"
profile_media_lifecycle="$p4_run_dir/profile-media-lifecycle.tsv"
: >"$boot_log"
require_tool rg ripgrep
require_tool nc netcat-openbsd
require_tool timeout coreutils
require_tool seq coreutils
require_tool sha256sum coreutils
require_tool od coreutils
require_tool python3 python3
require_nc_unix

# Keep the resource journal anchored to an inherited run-directory fd.  The
# journal is opened before any profile producer (helper or QEMU) starts, with
# O_APPEND, and every lifecycle record is fsync'd before the next transition.
exec {p4_run_dir_fd}<"$p4_run_dir" ||
    fail 'could not open the P4 run directory fd'
exec {resource_journal_fd}>>"/proc/$$/fd/$p4_run_dir_fd/${profile_media_lifecycle##*/}" ||
    fail 'could not open the append-only profile resource journal'
resource_journal_path="$p4_run_dir/profile-media-lifecycle.tsv"
chmod 600 -- "$resource_journal_path"
resource_journal_flags=$(awk '$1 == "flags:" { print $2 }' \
    "/proc/$$/fdinfo/$resource_journal_fd")
(( (8#$resource_journal_flags & 8#2000) == 8#2000 )) ||
    fail 'profile resource journal is not opened with O_APPEND'
printf '# cangyao-f4-resource-journal-v1\n' >&"$resource_journal_fd"
printf 'event\trun_id\ttimestamp\tpid\tprofile\tvariant\trun_dir_fd\trun_dir_dev\trun_dir_inode\trun_dir_type\trun_dir_mode\tjournal_fd\tjournal_flags\tjournal_dev\tjournal_inode\tjournal_type\tjournal_mode\tmedia_dir_fd\tmedia_dir_flags\tmedia_path\tmedia_dev\tmedia_inode\tmedia_type\tmedia_mode\thelper_pid\tchildren\toutcome\tlistener_fd\tlistener_flags\tlistener_socket\tlistener_dev\tlistener_inode\tlistener_type\tlistener_mode\n' \
    >&"$resource_journal_fd"
resource_journal_fsync "$resource_journal_fd" ||
    fail 'could not fsync the initial profile resource journal'
resource_journal_record journal_created - - open ||
    fail 'could not record profile resource journal creation'

if [[ -n $p4_profile ]]; then
    case $p4_profile in
    baseline)
        [[ -z $p4_variant || $p4_variant == normal ]] ||
            fail 'baseline profile accepts only CANGYAO_P4_VARIANT=normal'
        p4_variant=normal
        ;;
    storage|network|input|external) ;;
    *)
        fail "invalid CANGYAO_P4_PROFILE=$p4_profile"
        ;;
    esac
    if [[ $p4_profile != baseline && ! $p4_profile:$p4_variant =~ ^storage:(scsi-pci|scsi-hd|core|uas)$ &&
          ! $p4_profile:$p4_variant =~ ^network:(e1000|igb|vmxnet3)$ &&
          ! $p4_profile:$p4_variant =~ ^input:(pci-keyboard|core-keyboard|pci-mouse|core-mouse|usb-keyboard|usb-mouse)$ &&
          ! $p4_profile:$p4_variant =~ ^external:(vhost-user-blk|9p)$ ]]; then
        fail "invalid CANGYAO_P4_PROFILE/CANGYAO_P4_VARIANT combination: $p4_profile/$p4_variant"
    fi
fi
[[ -x $qemu_bin ]] || fail "QEMU binary is not executable: $qemu_bin"
require_file "$opensbi_bin" "OpenSBI firmware"
require_file "$uboot_bin" "U-Boot image"
require_file "$kernel_image" "Linux Image"
require_file "$initrd_image" "Buildroot initrd"
if [[ $p4_dtb_compat != 0 && $p4_dtb_compat != 1 ]]; then
    fail "CANGYAO_P4_DTB_COMPAT must be 0 or 1"
fi
if [[ $p4_dtb_compat == 1 ]]; then
    require_file "$linux_dtb" "Linux device tree blob"
    #
    # The compat mode exists to show the machine still accepts an externally
    # built DTB.  It is pinned to 4 GiB because that is the only size the
    # static blob describes; it is NOT the maturity boot.
    #
    ram_size=4G
else
    require_file "$linux_dts" "Linux SoC device tree source"
fi
[[ $uboot_delay =~ ^[0-9]+$ ]] || fail "CANGYAO_UBOOT_DELAY must be a whole number of seconds"
[[ $timeout_limit =~ ^[0-9]+s$ ]] ||
    fail "CANGYAO_P4_TIMEOUT must be seconds with an s suffix (e.g. 150s)"
if [[ -n $disabled_probe && ! $disabled_probe =~ ^(CPU|AIA|AIA_INTERRUPTS|SERIAL|PCIE|IOMMU|GPU|NVME|UFS|VSERIAL|CAN|ETH0|AHCI|SDHCI|DRIVERS|TIMER|WDT|PWM|GPIO|I2C|SPI|DMA|DMA_IO|OTP|ADC|TSADC|PVT|RTC|EEPROM|LED|SPINOR|DWC2|VRNG|SOUND|CRYPTO|TABLET)$ ]]; then
    fail "CANGYAO_P4_DISABLE_REQUIRED must name one required guest probe"
fi
if [[ -n $disabled_probe ]]; then
    bootargs+=" cangyao_probe_disable=$disabled_probe"
fi
if [[ $omit_aia_interrupt_marker != 0 && $omit_aia_interrupt_marker != 1 ]]; then
    fail "CANGYAO_P4_OMIT_AIA_INTERRUPTS_MARKER must be 0 or 1"
fi
if [[ $omit_aia_interrupt_marker == 1 ]]; then
    bootargs+=" cangyao_probe_omit_aia_interrupt_marker=1"
fi

if [[ $p4_extended_io != 0 && $p4_extended_io != 1 ]]; then
    fail "CANGYAO_P4_EXTENDED_IO must be 0 or 1"
fi
if [[ $p4_extended_io_mode != normal && $p4_extended_io_mode != nomsi ]]; then
    fail "CANGYAO_P4_EXTENDED_IO_MODE must be normal or nomsi"
fi
if [[ -n $p4_extended_io_disabled_backend && ! $p4_extended_io_disabled_backend =~ ^(GEM0|GEM1|AHCI|SDHCI0|USB|VBLK|VNET|XHCI2|E1000E)$ ]]; then
    fail "CANGYAO_P4_EXTENDED_IO_DISABLE_BACKEND must name GEM0, GEM1, AHCI, SDHCI0, USB, VBLK, VNET, XHCI2, or E1000E"
fi
if [[ -n $p4_extended_io_disabled_backend && $p4_extended_io != 1 ]]; then
    fail "CANGYAO_P4_EXTENDED_IO_DISABLE_BACKEND requires CANGYAO_P4_EXTENDED_IO=1"
fi
if [[ $p4_extended_io == 1 ]]; then
    # Strict RISC-V IOMMU translation makes the full TCG storage/network/USB
    # sweep slower than the pre-IOMMU machine.  Keep the ordinary P4 budget
    # unchanged, but give P4 extended I/O enough time to reach its explicit IO_PASS marker.
    timeout_limit=${CANGYAO_P4_EXTENDED_IO_TIMEOUT:-360s}
    [[ $timeout_limit =~ ^[0-9]+s$ ]] ||
        fail "CANGYAO_P4_EXTENDED_IO_TIMEOUT must be seconds with an s suffix (e.g. 360s)"
    mkdir -p "$p4_extended_io_evidence_dir"
    p4_extended_io_run_dir=$(mktemp -d \
        "$p4_extended_io_evidence_dir/${run_id}-${p4_extended_io_mode}.XXXXXX")
    netdev_log="$p4_extended_io_run_dir/netdev-help.log"
    "$qemu_bin" -netdev help >"$netdev_log" 2>&1
    rg -qx 'user' "$netdev_log" ||
        fail "P4 extended-I/O GEM gateway validation requires QEMU netdev user (libslirp); see $netdev_log"
    capture_xhci_qom_tree
    create_p4_extended_io_media
    bootargs+=" cangyao_io=1 cangyao_io_mode=$p4_extended_io_mode cangyao_phase=late"
    if [[ $p4_extended_io_mode == nomsi ]]; then
        # The RISC-V PCI IOMMU driver is MSI-only.  The nomsi scenario tests
        # the PCI INTx fallback, so disable the IOMMU core as well and leave
        # QEMU's reset mode at BARE instead of creating unresolved suppliers.
        # pciehp normally uses the port service IRQ for its delayed safe-unplug
        # request.  With every PCI function forced onto shared INTx, use the
        # kernel's supported polling mode for the root-port lifecycle while
        # the endpoint probes below continue to prove real INTx delivery.
        bootargs+=" pci=nomsi iommu=off pciehp.pciehp_poll_mode=1 pciehp.pciehp_poll_time=1"
    fi
fi

if [[ -n $p4_profile && $p4_profile != baseline ]]; then
    resolve_profile_run_identity
    profile_media_dir=$(mktemp -d "$p4_run_dir/profile-media.XXXXXX")
    chmod 700 -- "$profile_media_dir"
    profile_media_canonical=$(readlink -f -- "$profile_media_dir")
    profile_media_dir=$profile_media_canonical
    profile_media_identity=$(resource_stat_identity "$profile_media_dir") ||
        fail 'could not stat profile media directory'
    IFS='|' read -r profile_media_dev profile_media_inode profile_media_type profile_media_mode \
        <<<"$profile_media_identity" || fail 'could not parse profile media directory identity'
    [[ $profile_media_canonical == "$profile_media_dir" &&
       $profile_media_type == directory && $profile_media_mode == 700 ]] ||
        fail 'profile media directory failed private identity pinning'
    exec {profile_media_dir_fd}<"$profile_media_dir"
    profile_media_dir_flags=$(awk '$1 == "flags:" { print $2 }' \
        "/proc/$$/fdinfo/$profile_media_dir_fd")
    [[ -n $profile_media_dir_flags ]] ||
        fail 'could not read profile media directory fd flags'
    profile_media_socket_dir="/proc/$$/fd/$profile_media_dir_fd"
    profile_lifecycle_record allocation - - - ||
        fail 'could not record profile media allocation'
    profile_qemu_args=()
    case $p4_profile:$p4_variant in
    storage:*)
        truncate -s 64M "$profile_media_dir/scsi.raw"
        profile_qemu_args+=(
            -drive "if=none,id=cangyao-profile-scsi,file=$profile_media_dir/scsi.raw,format=raw,auto-read-only=off"
        )
        case $p4_variant in
        scsi-pci|core)
            profile_qemu_args+=(-device "virtio-scsi-pci,bus=cangyao-rp2,addr=0x0,id=cangyao-profile-scsi")
            if [[ $p4_profile_disable != scsi-media ]]; then
                profile_qemu_args+=(-device "scsi-hd,drive=cangyao-profile-scsi,bus=cangyao-profile-scsi.0,drive=cangyao-profile-scsi,id=cangyao-profile-scsi-disk")
            fi
            ;;
        scsi-hd)
            profile_qemu_args+=(-device "virtio-scsi-pci,bus=cangyao-rp2,addr=0x0,id=cangyao-profile-scsi")
            if [[ $p4_profile_disable != scsi-media ]]; then
                profile_qemu_args+=(-device "scsi-hd,drive=cangyao-profile-scsi,bus=cangyao-profile-scsi.0,drive=cangyao-profile-scsi,id=cangyao-profile-scsi-disk")
            fi
            ;;
        uas)
            profile_qemu_args+=(
                -device "nec-usb-xhci,bus=cangyao-rp2,addr=0x0,id=cangyao-profile-xhci"
                -device "usb-uas,bus=cangyao-profile-xhci.0,id=cangyao-profile-uas"
                -drive "if=none,id=cangyao-profile-uas,file=$profile_media_dir/scsi.raw,format=raw,auto-read-only=off"
                -device "scsi-hd,bus=cangyao-profile-uas.0,drive=cangyao-profile-uas,id=cangyao-profile-uas-lun"
            )
            ;;
        esac
        bootargs+=" cangyao_profile=storage cangyao_profile_variant=$p4_variant"
        ;;
    network:e1000|network:igb|network:vmxnet3)
        if [[ $p4_profile_disable != netdev ]]; then
            case $p4_variant in
            e1000|igb|vmxnet3) profile_model=$p4_variant ;;
            esac
            profile_qemu_args+=(
                -netdev "user,id=cangyao-profile-net,net=10.0.30.0/24,host=10.0.30.2"
                -device "$profile_model,bus=cangyao-rp2,addr=0x0,netdev=cangyao-profile-net,id=cangyao-profile-net-dev"
            )
        fi
        bootargs+=" cangyao_profile=network cangyao_profile_variant=$p4_variant"
        ;;
    input:*)
        case $p4_variant in
        pci-keyboard|core-keyboard) profile_input=(virtio-keyboard-pci) ;;
        pci-mouse|core-mouse) profile_input=(virtio-mouse-pci) ;;
        usb-keyboard) profile_input=(usb-kbd) ;;
        usb-mouse) profile_input=(usb-mouse) ;;
        esac
        if [[ $p4_variant == usb-* ]]; then
            profile_qemu_args+=(-device "nec-usb-xhci,bus=cangyao-rp2,addr=0x0,id=cangyao-profile-xhci")
            if [[ $p4_profile_disable != feeder ]]; then
                profile_qemu_args+=(-device "${profile_input[0]},bus=cangyao-profile-xhci.0,id=cangyao-profile-input")
            fi
        else
            if [[ $p4_profile_disable != feeder ]]; then
                profile_qemu_args+=(-device "${profile_input[0]},bus=cangyao-rp2,addr=0x0,id=cangyao-profile-input")
            fi
        fi
        bootargs+=" cangyao_profile=input cangyao_profile_variant=$p4_variant"
        ;;
    external:vhost-user-blk)
        [[ $p4_profile_disable != helper ]] || fail 'vhost-user-blk helper disabled by negative control'
        [[ -n ${CANGYAO_VHOST_USER_BLK:-} && -x ${CANGYAO_VHOST_USER_BLK} ]] ||
            fail 'external vhost-user-blk profile requires executable CANGYAO_VHOST_USER_BLK'
        # The RISC-V IOMMU cannot translate vhost-user shared-memory rings,
        # so this opt-in external profile disables it for the machine.
        # NOTE: iommu=off is re-applied next to the machine_arg assembly
        # below; appends here would be wiped by that later assignment.
        truncate -s 64M "$profile_media_dir/vhost.raw"
        profile_qemu_args+=(
            -chardev "socket,id=cangyao-profile-vhost,path=$profile_media_socket_dir/vhost.sock"
            -device "vhost-user-blk-pci,chardev=cangyao-profile-vhost,bus=cangyao-rp2,addr=0x0,id=cangyao-profile-vhost"
        )
        bootargs+=" cangyao_profile=external cangyao_profile_variant=vhost-user-blk"
        ;;
    external:9p)
        [[ $p4_profile_disable != export ]] || fail '9p export disabled by negative control'
        profile_qemu_args+=(
            -fsdev "local,id=cangyao-profile-9p,path=$profile_media_dir/9p-root,security_model=none"
            -device "virtio-9p-pci,fsdev=cangyao-profile-9p,mount_tag=cangyao-profile-9p,bus=cangyao-rp2,addr=0x0,id=cangyao-profile-9p"
        )
        mkdir "$profile_media_dir/9p-root"
        printf 'CANGYAO-9P-HOST\n' >"$profile_media_dir/9p-root/host-payload"
        bootargs+=" cangyao_profile=external cangyao_profile_variant=9p"
        ;;
    esac
    case $interrupt_mode in
    normal) ;;
    nomsi)
        bootargs+=' pci=nomsi iommu=off cangyao_io_mode=nomsi'
        ;;
    *)
        fail 'CANGYAO_P4_INTERRUPT_MODE must be normal or nomsi'
        ;;
    esac
fi

if [[ $p4_profile == external && $p4_variant == vhost-user-blk ]]; then
    start_vhost_helper_prebound \
        "$CANGYAO_VHOST_USER_BLK" "$profile_media_socket_dir/vhost.sock" \
        "$profile_media_dir/vhost.raw" "$p4_run_dir/profile-vhost-helper.log" \
        "$p4_run_dir/profile-vhost-listener.fd"
    profile_vhost_helper_reaped=0
    [[ $profile_vhost_helper_pid =~ ^[0-9]+$ ]] ||
        fail 'could not start prebound vhost-user-blk helper'
    for ((attempt = 0; attempt < 100; attempt++)); do
        [[ -S $profile_media_socket_dir/vhost.sock &&
           -s $p4_run_dir/profile-vhost-listener.fd ]] && {
            profile_pid_is_owned_helper "$profile_vhost_helper_pid" || break
            break
        }
        kill -0 "$profile_vhost_helper_pid" 2>/dev/null || break
        sleep .05
    done
    [[ -S $profile_media_socket_dir/vhost.sock ]] || {
        fail 'vhost-user-blk helper did not create its socket'
    }
    [[ -s $p4_run_dir/profile-vhost-listener.fd ]] ||
        fail 'vhost-user-blk helper did not publish its inherited listener fd'
    profile_pid_is_owned_helper "$profile_vhost_helper_pid" ||
        fail 'vhost-user-blk helper is not owned by the verifier process'
    IFS=$'\t' read -r profile_vhost_listener_fd profile_vhost_listener_flags < \
        "$p4_run_dir/profile-vhost-listener.fd"
    [[ $profile_vhost_listener_fd =~ ^[0-9]+$ &&
       $profile_vhost_listener_flags =~ ^[0-7]+$ ]] ||
        fail 'vhost-user-blk listener fd metadata is malformed'
    profile_vhost_listener_socket="$profile_media_socket_dir/vhost.sock"
    profile_vhost_listener_identity=$(resource_stat_identity \
        "$profile_media_dir/vhost.sock") ||
        fail 'could not stat prebound vhost listener'
    IFS='|' read -r profile_vhost_listener_dev profile_vhost_listener_inode \
        profile_vhost_listener_type profile_vhost_listener_mode \
        <<<"$profile_vhost_listener_identity" ||
        fail 'could not parse prebound vhost listener identity'
    [[ $profile_vhost_listener_type == socket ]] ||
        fail 'vhost-user-blk prebound listener is not a socket'
    profile_lifecycle_record listener_bound - "$profile_vhost_helper_pid" \
        inherited-fd || fail 'could not record prebound vhost listener'
    profile_lifecycle_record helper_started - "$profile_vhost_helper_pid" running ||
        fail 'could not record profile helper allocation'
fi

initrd_size=$(stat -c %s "$initrd_image")
printf -v initrd_size_hex '%x' "$initrd_size"

# SoC DWC2 USB host: attach a real usb-storage child on usb-bus.0 (the DWC2 at
# fc000000).  Created unconditionally because the DWC2 storage probe runs in
# every boot, not only in P4 extended-I/O mode.
run_media_dir=$(mktemp -d "${TMPDIR:-/tmp}/cyp4-m.XXXXXX")
run_media_dir_canonical=$(readlink -f -- "$run_media_dir")
run_media_dir_identity=$(resource_stat_identity "$run_media_dir") ||
    fail 'could not stat run media directory'
[[ $run_media_dir == "$run_media_dir_canonical" &&
   ! -L $run_media_dir ]] || fail 'run media directory failed path pinning'
exec {run_media_dir_fd}<"$run_media_dir" ||
    fail 'could not open run media directory fd'
run_media_dir_flags=$(awk '$1 == "flags:" { print $2 }' \
    "/proc/$$/fdinfo/$run_media_dir_fd")
[[ $run_media_dir_flags =~ ^[0-7]+$ ]] ||
    fail 'could not read run media directory fd flags'
run_media_cleanup_status='active'
dwc2_disk="$run_media_dir/dwc2.raw"
nvme_disk="$run_media_dir/nvme.raw"
ufs_disk="$run_media_dir/ufs.raw"
dd if=/dev/zero of="$dwc2_disk" bs=1M count=16 status=none
dd if=/dev/zero of="$nvme_disk" bs=1M count=16 status=none
dd if=/dev/zero of="$ufs_disk" bs=1M count=16 status=none
printf 'Cangyao P4: OpenSBI -> U-Boot -> Linux -> Buildroot\n'
printf 'boot log: %s\n' "$boot_log"

#
# The maturity boot runs on the DTB cangyao_rv64_create_fdt() generates, which
# U-Boot passes on through ${fdtcontroladdr}.  Injecting an externally built
# -dtb would mask defects in that generated tree, so it happens only in the
# explicitly requested compat mode below.  The i2c-ddc slave is the only bus
# slave the model does not instantiate itself and is required by the guest
# I2C data-path probe.
#
machine_arg=cangyao-rv64
machine_arg+=,audiodev=cangyao-audio
if [[ ($p4_extended_io == 1 && $p4_extended_io_mode == nomsi) ||
      (-n $p4_profile && $interrupt_mode == nomsi) ||
      ($p4_profile == external && $p4_variant == vhost-user-blk) ]]; then
        machine_arg+=,iommu=off
fi
if [[ $p4_profile == external && $p4_variant == vhost-user-blk ]]; then
    #
    # The vhost-user backend learns guest memory only through regions that
    # carry a file descriptor; anonymous -m RAM has none, so every region
    # is silently dropped and the ring addresses cannot resolve ("Invalid
    # vring_addr message").  Share the RAM explicitly.  This has to live
    # next to the final machine_arg assembly: the profile case block above
    # runs before machine_arg is initialized here.
    machine_arg+=,memory-backend=cangyao-ram
    profile_qemu_args_pre=(-object "memory-backend-memfd,share=on,id=cangyao-ram,size=$ram_size")
else
    profile_qemu_args_pre=()
fi
qemu_args=(
    -machine "$machine_arg" -m "$ram_size" -nographic -monitor none -serial stdio
    "${profile_qemu_args_pre[@]}"
    -audiodev "wav,id=cangyao-audio,path=$audio_wav"
    -bios "$opensbi_bin" -kernel "$uboot_bin"
    -device "loader,file=$kernel_image,addr=$kernel_addr,force-raw=on"
    -device "loader,file=$initrd_image,addr=$initrd_addr,force-raw=on"
    -device "i2c-ddc,bus=i2c-bus.3,address=0x50"
    -drive "if=none,id=cangyao-dwc2,file=$dwc2_disk,format=raw,auto-read-only=off"
    -device "usb-storage,bus=usb-bus.0,drive=cangyao-dwc2,id=cangyao-dwc2-storage"
    -drive "if=none,id=cangyao-nvme-media,file=$nvme_disk,format=raw,auto-read-only=off"
    -device "nvme-ns,bus=cangyao-nvme,drive=cangyao-nvme-media,nsid=1"
    -drive "if=none,id=cangyao-ufs-media,file=$ufs_disk,format=raw,auto-read-only=off"
    -device "ufs-lu,bus=cangyao-ufs,drive=cangyao-ufs-media,lun=0"
    -chardev "socket,id=cangyao-vserial-chardev,path=$run_media_dir/vserial.sock"
    -device "virtserialport,bus=cangyao-vserial.0,chardev=cangyao-vserial-chardev,name=org.cangyao.control"
)
if [[ $p4_extended_io == 1 ]]; then
    tablet_qmp_socket="$run_media_dir/tablet-qmp.sock"
    tablet_qmp_log="$p4_run_dir/tablet-qmp.log"
    qemu_args+=( -qmp "unix:$tablet_qmp_socket,server=on,wait=off" )
fi
vserial_socket="$run_media_dir/vserial.sock"
vserial_capture="$p4_run_dir/virtserial-host-rx.bin"
vserial_tx_fifo="$run_media_dir/vserial-tx"
vserial_feeder_stop="$run_media_dir/vserial-feeder-stop"
mkfifo "$vserial_tx_fifo"
nc -lU "$vserial_socket" <"$vserial_tx_fifo" >"$vserial_capture" &
vserial_nc_pid=$!
exec {vserial_tx_fd}>"$vserial_tx_fifo"
for ((attempt = 0; attempt < 80; attempt++)); do
    [[ -S $vserial_socket ]] && break
    sleep 0.1
done
[[ -S $vserial_socket ]] || fail "virtio-serial host listener did not create its socket"
(
    phase=init
    for ((attempt = 0; attempt < 1200; attempt++)); do
        [[ -e $vserial_feeder_stop ]] && exit 1
        if [[ $phase == init ]]; then
            if rg -q '^CANGYAO_GUEST_IO_VSERIAL_READY_PHASE=init\r?$' "$boot_log"; then
                printf '%s' 'CANGYAO-HOST-TO-GUEST' >&"$vserial_tx_fd"
                phase=late
            fi
        elif [[ -f $vserial_capture ]] &&
             (( $(stat -c %s "$vserial_capture") >= 21 )); then
            printf '%s' 'CANGYAO-HOST-TO-GUEST' >&"$vserial_tx_fd"
            exit 0
        fi
        sleep 0.1
    done
    printf 'virtio-serial host feeder timed out waiting for %s readiness\n' "$phase" >&2
    exit 1
) &
vserial_feeder_pid=$!
if [[ $p4_dtb_compat == 1 ]]; then
    qemu_args+=( -dtb "$linux_dtb" )
else
    #
    # The generated tree is only usable as a contract if it still matches the
    # Linux DTS.  Gate the boot on that, so a regression in the FDT generator
    # fails here rather than surfacing as an unexplained guest probe failure.
    #
    printf 'Cangyao P4: DTS parity gate (QEMU-generated FDT vs Linux SoC DTS)\n'
    python3 "$script_dir/check-cangyao-dts-parity.py" \
        --qemu "$qemu_bin" \
        --linux-dts "$linux_dts" \
        --exceptions "$script_dir/cangyao-dts-parity-exceptions.tsv" \
        --memory "$ram_size" --smp 11 ||
        fail "the generated FDT diverges from the Linux SoC DTS contract"
fi
#
# Catalog wave: SPI-NOR flash (m25p80 family).  CANGYAO_SPIFLASH is a
# "<label>:<pl022-mmio-base>:<model>:<expected-6-byte-rdid>:<bytes>" spec.
#
# Exactly one entry is accepted, because exactly one flash can be attached:
#
#   * hw/ssi/pl022.c drives no chip select and ssi_transfer() (hw/ssi/ssi.c:156)
#     ORs the replies of every child of a bus, so two flashes on one PL022 are
#     not decodable, and
#   * all six PL022 instances name their bus "ssi" (hw/ssi/pl022.c:292) while
#     qbus_find() (system/qdev-monitor.c:503) resolves both "bus=ssi" and any
#     absolute path to the first match with no index syntax, so buses 2..6
#     cannot be addressed from the command line at all.
#
# The catalog-wide RDID proof therefore lives in the P3 qtest
# (test_p3_spi_nor_jedec_readback), which gives each part its own machine.
# This hook remains for cross-checking a single part from inside a real boot.
#
if [[ -n $spiflash_wave ]]; then
    spiflash_guest_spec=
    spiflash_media_dir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-spiflash.XXXXXX")
    spiflash_media_canonical=$(readlink -f -- "$spiflash_media_dir")
    spiflash_media_identity=$(resource_stat_identity "$spiflash_media_dir") ||
        fail 'could not stat SPI-NOR media directory'
    [[ $spiflash_media_dir == "$spiflash_media_canonical" &&
       ! -L $spiflash_media_dir ]] || fail 'SPI-NOR media directory failed path pinning'
    spiflash_media_cleanup_status=active
    spiflash_index=0
    IFS=',' read -ra spiflash_entries <<<"$spiflash_wave"
    ((${#spiflash_entries[@]} == 1)) ||
        fail "CANGYAO_SPIFLASH takes exactly one entry (got ${#spiflash_entries[@]}); only one SSI bus is addressable, so extra flashes would silently share a bus and OR their replies"
    for entry in "${spiflash_entries[@]}"; do
        IFS=':' read -r sf_label sf_base sf_model sf_rdid sf_bytes <<<"$entry"
        [[ -n $sf_label && -n $sf_base && -n $sf_model && -n $sf_rdid && -n $sf_bytes ]] ||
            fail "malformed CANGYAO_SPIFLASH entry: $entry"
        [[ $sf_base =~ ^(0[xX])?[0-9a-fA-F]+$ ]] ||
            fail "CANGYAO_SPIFLASH PL022 base must be hexadecimal: $sf_base"
        sf_base_digits=${sf_base#0x}
        sf_base_digits=${sf_base_digits#0X}
        printf -v sf_base_canonical '0x%x' "$((16#$sf_base_digits))"
        [[ $sf_base_canonical == 0xfecc1000 ]] ||
            fail "CANGYAO_SPIFLASH PL022 base $sf_base is not the wired SPI5 base 0xfecc1000"
        #
        # The label is pasted straight into a guest marker name, and that
        # marker is what the verification matrix redeems a qemu_transport
        # claim against.  A label carrying anything but [A-Z0-9_] could shape
        # a marker that matches a claim it did not prove, so reject it here
        # rather than emit it.
        #
        [[ $sf_label =~ ^[A-Z0-9_]+$ ]] ||
            fail "CANGYAO_SPIFLASH label is not [A-Z0-9_]+: $sf_label"
        #
        # An all-zero RDID is what an EMPTY bus reads back, so a model whose
        # real answer is all zeros cannot be told apart from one that was
        # never attached.  Such a wave would "pass" without proving anything.
        #
        if [[ $sf_rdid =~ ^0+$ ]]; then
            fail "CANGYAO_SPIFLASH expects an all-zero RDID for $sf_model, which is indistinguishable from an unpopulated bus"
        fi
        # m25p80 rejects a backend whose size differs from the model's array.
        sf_disk="$spiflash_media_dir/$sf_label.raw"
        truncate -s "$sf_bytes" "$sf_disk"
        qemu_args+=(
            -drive "if=none,id=cangyao-sf$spiflash_index,file=$sf_disk,format=raw,auto-read-only=off"
            -device "$sf_model,bus=ssi,drive=cangyao-sf$spiflash_index"
        )
        spiflash_guest_spec+="${spiflash_guest_spec:+,}$sf_label:$sf_base_digits:$sf_rdid"
        spiflash_index=$((spiflash_index + 1))
    done
    bootargs+=" cangyao_spiflash=$spiflash_guest_spec"
fi
if [[ $p4_extended_io == 1 ]]; then
    if [[ $p4_extended_io_disabled_backend == GEM0 ]]; then
        qemu_args+=( -nic "user,model=cangyao-detached-gem0,net=10.0.2.0/24" )
    else
        qemu_args+=( -nic "user,model=cangyao-gem0,net=10.0.2.0/24" )
    fi
    if [[ $p4_extended_io_disabled_backend == GEM1 ]]; then
        qemu_args+=( -nic "user,model=cangyao-detached-gem1,net=10.0.3.0/24" )
    else
        qemu_args+=( -nic "user,model=cangyao-gem1,net=10.0.3.0/24" )
    fi
    p4_extended_io_network_log="$p4_extended_io_run_dir/network-topology.log"
    {
        printf 'gem0_controller=fe1b0000.ethernet\n'
        printf 'gem0_nic=%q\n' "${qemu_args[${#qemu_args[@]}-3]}"
        printf 'gem1_controller=fe1c0000.ethernet\n'
        printf 'gem1_nic=%q\n' "${qemu_args[${#qemu_args[@]}-1]}"
    } >"$p4_extended_io_network_log"
    if [[ $p4_extended_io_disabled_backend != AHCI ]]; then
        qemu_args+=(
            -drive "if=none,id=cangyao-ahci,file=$ahci_disk,format=raw,auto-read-only=off"
            -device "ide-hd,bus=ide.0,drive=cangyao-ahci,id=cangyao-ahci-disk"
        )
    fi
    if [[ $p4_extended_io_disabled_backend != SDHCI0 ]]; then
        qemu_args+=( -drive "if=sd,index=0,file=$sdhci0_disk,format=raw,auto-read-only=off" )
    fi
    if [[ $p4_extended_io_disabled_backend != USB ]]; then
        qemu_args+=(
            -drive "if=none,id=cangyao-usb,file=$usb_disk,format=raw,auto-read-only=off"
            -device "usb-storage,bus=usb-bus.2,drive=cangyao-usb,id=cangyao-usb-storage"
        )
    fi
    # Catalog wire-in (#3): mature PCIe models plugged at runtime via -device.
    # Linux enumerates them by ECAM config-space scan, so no DTB change is
    # needed and the machine source stays frozen.
    if [[ $p4_extended_io_disabled_backend != VBLK ]]; then
        qemu_args+=(
            -drive "if=none,id=cangyao-vblk,file=$vblk_disk,format=raw,auto-read-only=off"
            -device "virtio-blk-pci,bus=pcie.0,addr=0x6,drive=cangyao-vblk,id=cangyao-vblk-dev"
        )
    fi
    if [[ $p4_extended_io_disabled_backend != VNET ]]; then
        qemu_args+=(
            -netdev "user,id=cangyao-vnet,net=10.0.4.0/24,host=10.0.4.2"
            -device "virtio-net-pci,bus=pcie.0,addr=0x7,netdev=cangyao-vnet,id=cangyao-vnet-dev"
        )
    fi
    if [[ $p4_extended_io_disabled_backend != XHCI2 ]]; then
        qemu_args+=(
            -device "nec-usb-xhci,bus=pcie.0,addr=0x9,id=cangyao-xhci2"
            -drive "if=none,id=cangyao-usb2,file=$usb2_disk,format=raw,auto-read-only=off"
            -device "usb-storage,bus=cangyao-xhci2.0,drive=cangyao-usb2,id=cangyao-usb2-storage"
        )
    fi
    if [[ $p4_extended_io_disabled_backend != E1000E ]]; then
        qemu_args+=(
            -netdev "user,id=cangyao-e1000e,net=10.0.5.0/24,host=10.0.5.2"
            -device "e1000e,bus=pcie.0,addr=0x0a,netdev=cangyao-e1000e,id=cangyao-e1000e-dev"
        )
        if [[ $p4_extended_io_mode == normal ]]; then
            qemu_args+=(
                -netdev "user,id=cangyao-e1000e-aer,net=10.0.6.0/24,host=10.0.6.2"
                -device "e1000e,bus=cangyao-rp1,addr=0x0,netdev=cangyao-e1000e-aer,id=cangyao-e1000e-aer-dev"
            )
        fi
    fi
fi

if ((${#profile_qemu_args[@]})); then
    qemu_args+=("${profile_qemu_args[@]}")
fi
if [[ $p4_profile == input ]]; then
    profile_qmp_socket="$profile_media_socket_dir/q.sock"
    qemu_args+=( -qmp "unix:$profile_qmp_socket,server=on,wait=off" )
fi
if [[ -n $p4_profile ]]; then
    profile_qemu_pidfile="$profile_media_dir/qemu.pid"
    qemu_args+=( -pidfile "$profile_qemu_pidfile" )
fi

set +e
if [[ $p4_extended_io == 1 ]]; then
    p4_extended_io_stream_dir=$(mktemp -d "${TMPDIR:-/tmp}/cangyao-p4-io-serial.XXXXXX")
    p4_extended_io_stream_canonical=$(readlink -f -- "$p4_extended_io_stream_dir")
    p4_extended_io_stream_identity=$(resource_stat_identity \
        "$p4_extended_io_stream_dir") ||
        fail 'could not stat extended-I/O serial stream directory'
    [[ $p4_extended_io_stream_dir == "$p4_extended_io_stream_canonical" &&
       ! -L $p4_extended_io_stream_dir ]] ||
        fail 'extended-I/O serial stream directory failed path pinning'
    p4_extended_io_stream_cleanup_status=active
    p4_extended_io_stream_fifo="$p4_extended_io_stream_dir/serial"
    mkfifo "$p4_extended_io_stream_fifo"
    tee "$boot_log" <"$p4_extended_io_stream_fifo" &
    p4_extended_io_tee_pid=$!
    (
        # Keep the input feeder alive within the P4 extended-I/O 360 second budget.
        for ((attempt = 0; attempt < 3000; attempt++)); do
            if [[ -S $tablet_qmp_socket ]] &&
               rg -q '^CANGYAO_GUEST_IO_TABLET_READY=1\r?$' "$boot_log"; then
                break
            fi
            sleep 0.1
        done
        [[ -S $tablet_qmp_socket ]] &&
            rg -q '^CANGYAO_GUEST_IO_TABLET_READY=1\r?$' "$boot_log" || exit 1
        {
            printf '%s\n' '{"execute":"qmp_capabilities"}'
            printf '%s\n' '{"execute":"input-send-event","arguments":{"events":[{"type":"abs","data":{"axis":"x","value":20000}},{"type":"abs","data":{"axis":"y","value":400}}]}}'
        } | timeout 5s nc -U "$tablet_qmp_socket" >"$tablet_qmp_log" 2>&1 || true
        [[ $(rg -c '"return": \{\}' "$tablet_qmp_log" || true) -ge 2 ]]

        for ((attempt = 0; attempt < 1200; attempt++)); do
            rg -q '^CANGYAO_GUEST_IO_PCIE_HOTPLUG_READY=1\r?$' "$boot_log" && break
            sleep 0.1
        done
        rg -q '^CANGYAO_GUEST_IO_PCIE_HOTPLUG_READY=1\r?$' "$boot_log" || exit 1
        {
            printf '%s\n' '{"execute":"qmp_capabilities"}'
            printf '%s\n' '{"execute":"device_add","arguments":{"driver":"virtio-rng-pci","disable-legacy":"on","aer":true,"id":"cangyao-hotplug-rng","bus":"cangyao-rp0","addr":"0x0"}}'
        } | timeout 5s nc -U "$tablet_qmp_socket" >>"$tablet_qmp_log" 2>&1 || true

        for ((attempt = 0; attempt < 1200; attempt++)); do
            rg -q '^CANGYAO_GUEST_IO_PCIE_HOTPLUG_REMOVE_READY=1\r?$' "$boot_log" && break
            sleep 0.1
        done
        rg -q '^CANGYAO_GUEST_IO_PCIE_HOTPLUG_REMOVE_READY=1\r?$' "$boot_log" || exit 1
        {
            printf '%s\n' '{"execute":"qmp_capabilities"}'
            printf '%s\n' '{"execute":"device_del","arguments":{"id":"cangyao-hotplug-rng"}}'
        } | timeout 5s nc -U "$tablet_qmp_socket" >>"$tablet_qmp_log" 2>&1 || true

        for ((attempt = 0; attempt < 1200; attempt++)); do
            rg -q '^CANGYAO_GUEST_IO_PCIE_HOTPLUG_READD_READY=1\r?$' "$boot_log" && break
            sleep 0.1
        done
        rg -q '^CANGYAO_GUEST_IO_PCIE_HOTPLUG_READD_READY=1\r?$' "$boot_log" || exit 1
        # Linux removes the function before QEMU finishes object finalization.
        # Retry the management operation until QEMU releases the same slot;
        # every unsuccessful response stays in the evidence log.
        readd_ok=0
        for ((attempt = 0; attempt < 200; attempt++)); do
            readd_response=$({
                printf '%s\n' '{"execute":"qmp_capabilities"}'
                printf '%s\n' '{"execute":"device_add","arguments":{"driver":"virtio-rng-pci","disable-legacy":"on","aer":true,"id":"cangyao-hotplug-rng-readd","bus":"cangyao-rp0","addr":"0x0"}}'
            } | timeout 5s nc -U "$tablet_qmp_socket" 2>&1 || true)
            printf '%s\n' "$readd_response" >>"$tablet_qmp_log"
            if [[ $readd_response != *'"error"'* ]] &&
               [[ $(rg -c '"return": \{\}' <<<"$readd_response" || true) -ge 2 ]]; then
                readd_ok=1
                break
            fi
            sleep 0.1
        done
        [[ $readd_ok == 1 ]] || exit 1
        [[ $(rg -c '"return": \{\}' "$tablet_qmp_log" || true) -ge 8 ]]
        if [[ $p4_extended_io_mode == normal ]]; then
            for ((attempt = 0; attempt < 1200; attempt++)); do
                rg -q '^CANGYAO_GUEST_IO_PCIE_AER_READY=1\r?$' "$boot_log" && break
                sleep 0.1
            done
            rg -q '^CANGYAO_GUEST_IO_PCIE_AER_READY=1\r?$' "$boot_log" || exit 1
            aer_response=$({
                printf '%s\n' '{"execute":"qmp_capabilities"}'
                printf '%s\n' '{"execute":"human-monitor-command","arguments":{"command-line":"pcie_aer_inject_error cangyao-hotplug-rng-readd BAD_TLP"}}'
            } | timeout 5s nc -U "$tablet_qmp_socket" 2>&1 || true)
            printf '%s\n' "$aer_response" >>"$tablet_qmp_log"
            [[ $aer_response == *'OK id: cangyao-hotplug-rng-readd'* ]] || exit 1
            for ((attempt = 0; attempt < 1200; attempt++)); do
                rg -q '^CANGYAO_GUEST_IO_PCIE_AER_NONFATAL_READY=1\r?$' "$boot_log" && break
                sleep 0.1
            done
            rg -q '^CANGYAO_GUEST_IO_PCIE_AER_NONFATAL_READY=1\r?$' "$boot_log" || exit 1
            aer_response=$({
                printf '%s\n' '{"execute":"qmp_capabilities"}'
                printf '%s\n' '{"execute":"human-monitor-command","arguments":{"command-line":"pcie_aer_inject_error cangyao-e1000e-aer-dev UNSUP"}}'
            } | timeout 5s nc -U "$tablet_qmp_socket" 2>&1 || true)
            printf '%s\n' "$aer_response" >>"$tablet_qmp_log"
            [[ $aer_response == *'OK id: cangyao-e1000e-aer-dev'* ]] || exit 1
            for ((attempt = 0; attempt < 1200; attempt++)); do
                rg -q '^CANGYAO_GUEST_IO_PCIE_DPC_READY=1\r?$' "$boot_log" && break
                sleep 0.1
            done
            rg -q '^CANGYAO_GUEST_IO_PCIE_DPC_READY=1\r?$' "$boot_log" || exit 1
            aer_response=$({
                printf '%s\n' '{"execute":"qmp_capabilities"}'
                printf '%s\n' '{"execute":"human-monitor-command","arguments":{"command-line":"pcie_aer_inject_error cangyao-e1000e-aer-dev DLP"}}'
            } | timeout 5s nc -U "$tablet_qmp_socket" 2>&1 || true)
            printf '%s\n' "$aer_response" >>"$tablet_qmp_log"
            [[ $aer_response == *'OK id: cangyao-e1000e-aer-dev'* ]] || exit 1
        fi
    ) &
    tablet_qmp_feeder_pid=$!
    (
        sleep "$uboot_delay"
        printf '%s\n' "setenv bootargs $bootargs"
        printf '%s\n' "booti $kernel_addr $initrd_addr:0x$initrd_size_hex \${fdtcontroladdr}"
    ) | timeout "$timeout_limit" "$qemu_bin" "${qemu_args[@]}" >"$p4_extended_io_stream_fifo" 2>&1 &
    qemu_pid=$!
    while kill -0 "$qemu_pid" 2>/dev/null; do
        if rg -q 'Welcome to Buildroot' "$boot_log" &&
           rg -q 'CANGYAO_GUEST_IO_(PASS|FAIL)' "$boot_log"; then
            kill -TERM "$qemu_pid" 2>/dev/null || true
            break
        fi
        sleep 1
    done
    wait "$qemu_pid"
    qemu_status=$?
    wait "$p4_extended_io_tee_pid"
else
    if [[ $p4_profile == input ]]; then
        profile_qmp_socket="$profile_media_socket_dir/q.sock"
        rm -f "$profile_qmp_socket"
    fi
    (
        sleep "$uboot_delay"
        printf '%s\n' "setenv bootargs $bootargs"
        printf '%s\n' "booti $kernel_addr $initrd_addr:0x$initrd_size_hex \${fdtcontroladdr}"
    ) | timeout "$timeout_limit" "$qemu_bin" "${qemu_args[@]}" \
        2>&1 | tee "$boot_log" &
    qemu_pipeline_pid=$!
    if [[ -n $p4_profile ]]; then
        input_ready_count=0
        while kill -0 "$qemu_pipeline_pid" 2>/dev/null; do
            if [[ $p4_profile == input ]]; then
                current_ready_count=$(rg -c '^CANGYAO_GUEST_PROBE_PROFILE_INPUT_READY=1\r?$' "$boot_log" 2>/dev/null || true)
                current_ready_count=${current_ready_count:-0}
                while ((input_ready_count < current_ready_count)); do
                    sleep .25
                    profile_mouse_index=
                    case "$p4_variant" in
                    *mouse*)
                        profile_mouse_index=$(activate_profile_mouse)
                        ;;
                    esac
                    {
                        printf '%s\n' '{"execute":"qmp_capabilities"}'
                        case "$p4_variant" in
                        *keyboard*|usb-kbd)
                            for key in c a l g; do
                                printf '%s\n' "{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"key\",\"data\":{\"down\":true,\"key\":{\"type\":\"qcode\",\"data\":\"$key\"}}},{\"type\":\"key\",\"data\":{\"down\":false,\"key\":{\"type\":\"qcode\",\"data\":\"$key\"}}}]}}"
                            done
                            ;;
                        *mouse*)
                            printf '%s\n' "{\"execute\":\"human-monitor-command\",\"arguments\":{\"command-line\":\"mouse_set $profile_mouse_index\"}}"
                            for value in 1 2 3 4; do
                                printf '%s\n' "{\"execute\":\"input-send-event\",\"arguments\":{\"events\":[{\"type\":\"rel\",\"data\":{\"axis\":\"x\",\"value\":$value}},{\"type\":\"rel\",\"data\":{\"axis\":\"y\",\"value\":$value}}]}}"
                                sleep .1
                            done
                            ;;
                        esac
                    } | timeout 3 nc -U "$profile_qmp_socket" >>"$p4_run_dir/profile-input-qmp.log" 2>&1 || true
                    input_ready_count=$((input_ready_count + 1))
                done
            fi
            profile_pass_count=$(rg -c '^CANGYAO_GUEST_PROBE_PROFILE_(STORAGE|NETWORK|INPUT|EXTERNAL)_OK=1\r?$' "$boot_log" 2>/dev/null || true)
            profile_pass_count=${profile_pass_count:-0}
            if rg -q 'Welcome to Buildroot' "$boot_log" &&
               ((profile_pass_count >= 2)); then
                if [[ -r $profile_qemu_pidfile ]]; then
                    profile_qemu_pid=$(<"$profile_qemu_pidfile")
                    if profile_pid_is_owned_qemu "$profile_qemu_pid"; then
                        kill -TERM "$profile_qemu_pid" 2>/dev/null || true
                    else
                        profile_qemu_pid=
                        kill -TERM "$qemu_pipeline_pid" 2>/dev/null || true
                    fi
                else
                    kill -TERM "$qemu_pipeline_pid" 2>/dev/null || true
                fi
                break
            fi
            sleep .5
        done
    fi
    wait "$qemu_pipeline_pid"
    qemu_status=$?
    profile_qemu_pid=
fi
set -e

if [[ -n $vserial_feeder_stop ]]; then
    : >"$vserial_feeder_stop"
fi
if ! wait "$vserial_feeder_pid"; then
    fail 'virtio-serial host feeder did not complete init/late readiness handshake'
fi
vserial_feeder_pid=
if [[ $p4_extended_io == 1 ]]; then
    if ! wait "$tablet_qmp_feeder_pid"; then
        fail 'tablet QMP feeder did not inject the absolute input event'
    fi
    tablet_qmp_feeder_pid=
fi

if [[ $qemu_status != 0 && $qemu_status != 124 && $qemu_status != 143 ]]; then
    fail "QEMU exited with status $qemu_status"
fi

if [[ $p4_extended_io == 1 || -z $p4_profile ]]; then
    verify_audio_wav
fi

if [[ -n $p4_profile && $p4_profile != baseline ]] &&
   rg -q '^CANGYAO_GUEST_PROBE_PROFILE_(STORAGE|NETWORK|INPUT|EXTERNAL)_OK\r?$' "$boot_log"; then
    :
fi

if [[ $p4_extended_io == 1 && -z $p4_extended_io_disabled_backend ]]; then
    forbid_log '^CANGYAO_[A-Z0-9_]*FAIL(?:=[^[:space:]]*)?\r?$' \
        'guest emitted a failure evidence marker'
fi

if [[ $p4_extended_io != 1 && -n $p4_profile && $p4_profile == network ]]; then
    require_log 'CANGYAO_GUEST_PROBE_PROFILE_NETWORK_OK' 'network profile datapath probe'
fi

require_log 'OpenSBI v' 'OpenSBI banner'
require_log 'U-Boot ' 'U-Boot banner'
require_log 'Starting kernel' 'U-Boot kernel handoff'
require_log 'software IO TLB: mapped .*64MB' 'default 64 MiB SWIOTLB'
require_log 'Run /init as init process' 'Linux initramfs handoff'
require_log 'Welcome to Buildroot' 'Buildroot userspace'
require_log 'CANGYAO_GUEST_PROBE_CMDLINE=.*' 'guest kernel command line evidence'
require_log 'CANGYAO_GUEST_PROBE_ONLINE_CPUS=0-7' 'exactly eight guest online CPUs'
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1b36:000d.*1af4:1054.*' \
    'guest PCIe endpoint enumeration'
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1af4:1050.*' 'guest virtio GPU enumeration'
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1af4:1059.*' 'guest virtio sound enumeration'
if [[ $p4_extended_io == 1 || -z $p4_profile ]]; then
    require_log 'CANGYAO_GUEST_IO_VSND_PCM_BYTES=192000' \
        'virtio-sound guest PCM payload transfer'
    require_log 'CANGYAO_GUEST_IO_VSND_IRQ_DELTA=[1-9][0-9]*' \
        'virtio-sound PCI interrupt increase during playback'
    require_log 'CANGYAO_HOST_AUDIO_WAV_BYTES=[1-9][0-9]*' \
        'virtio-sound host WAV payload bytes'
    require_log 'CANGYAO_HOST_AUDIO_WAV_NONZERO=1' \
        'virtio-sound host WAV contains non-zero PCM data'
fi
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1b36:0010.*' 'guest NVMe controller enumeration'
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1b36:0013.*' 'guest UFS controller enumeration'
if [[ -z $p4_profile && ($p4_extended_io != 1 || $p4_extended_io_mode == normal) ]]; then
    require_log 'CANGYAO_GUEST_PROBE_PCI=.*1b36:0014.*' \
        'guest RISC-V IOMMU enumeration'
elif [[ -z $p4_profile ]]; then
    forbid_log 'CANGYAO_GUEST_PROBE_PCI=.*1b36:0014.*' \
        'the explicit IOMMU-off fallback must not enumerate an IOMMU endpoint'
fi

if [[ -n $p4_profile && $interrupt_mode == nomsi ]]; then
    rg -q ' pci=nomsi iommu=off' "$boot_log" ||
        fail 'nomsi profile boot argument evidence'
    cat >"$p4_run_dir/P4_PROFILE_NOMSI" <<EOF
profile=$p4_profile
variant=$p4_variant
EOF
fi
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1af4:1005.*' 'guest virtio RNG enumeration'
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1af4:1052.*' 'guest virtio tablet enumeration'
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1760:ff00.*' 'guest CTU CAN-FD controller enumeration'
require_log 'CANGYAO_GUEST_PROBE_PCI=.*1b36:000c.*' 'guest PCIe root-port enumeration'
if [[ -z $p4_profile ]]; then
    for probe in CPU AIA AIA_INTERRUPTS SERIAL PCIE IOMMU GPU NVME UFS VSERIAL CAN ETH0 AHCI SDHCI DRIVERS \
                 TIMER WDT PWM GPIO I2C SPI DMA DMA_IO OTP ADC TSADC PVT RTC \
                 EEPROM LED SPINOR DWC2 VRNG SOUND CRYPTO TABLET; do
        require_log "CANGYAO_GUEST_PROBE_${probe}_OK" "guest ${probe} probe"
    done
    require_log 'CANGYAO_GUEST_IO_CRYPTO_DRIVER=virtio_crypto_aes_cbc' 'virtio crypto algorithm driver'
    require_log 'CANGYAO_GUEST_IO_CRYPTO_CIPHERTEXT=66e94bd4ef8a2c3b884cfa59ca342b2e' 'AES-CBC known answer'
    require_log 'CANGYAO_GUEST_IO_CRYPTO_ROUNDTRIP_BYTES=16' 'AES-CBC decrypted payload'
    require_log 'CANGYAO_GUEST_IO_CRYPTO_IRQ_DELTA=[1-9][0-9]*' 'virtio crypto interrupt progress'
else
    for probe in CPU AIA SERIAL NVME \
                 TIMER WDT PWM GPIO I2C SPI DMA OTP ADC TSADC PVT RTC \
                 EEPROM LED SPINOR DWC2 VRNG; do
        require_log "CANGYAO_GUEST_PROBE_${probe}_OK" "guest ${probe} probe"
    done
fi
require_aia_interrupt_delivery
#
# Peripheral data-path evidence.  Each marker is a value the guest read back
# out of the QEMU model, not merely a successful driver bind.  SPI5 proves the
# controller loopback independently; SPI0's default NOR is proven through MTD.
#
require_log 'CANGYAO_GUEST_IO_TIMER_CLOCKSOURCE=cmsdk-apb-timer' \
    'guest clocksource switched to the CMSDK APB timer'
require_log 'CANGYAO_GUEST_IO_GPU_OUTPUT_COUNT=7' \
    'Linux DRM exposed all seven virtio-gpu outputs'
require_log 'CANGYAO_GUEST_IO_NVME_DEVICE=/dev/.*' \
    'Linux discovered the default NVMe namespace'
require_log 'CANGYAO_GUEST_IO_NVME_SIZE=16777216' \
    'Linux reported the 16 MiB NVMe namespace capacity'
if [[ -z $p4_profile ]]; then
    require_log 'CANGYAO_GUEST_IO_UFS_DEVICE=/dev/.*' \
        'Linux discovered the default UFS logical unit'
    require_log 'CANGYAO_GUEST_IO_UFS_SIZE=16777216' \
        'Linux reported the 16 MiB UFS logical-unit capacity'
fi
if [[ -n $p4_profile ]]; then
    :
elif [[ $p4_extended_io_mode == normal ]]; then
    require_log 'CANGYAO_GUEST_IO_IOMMU_DRIVER=.*/iommu_pci' \
        'Linux bound the upstream RISC-V IOMMU PCI driver'
    require_log 'CANGYAO_GUEST_IO_IOMMU_GROUP_COUNT=[1-9][0-9]*' \
        'Linux created one or more IOMMU isolation groups'
else
    require_log 'CANGYAO_GUEST_IO_IOMMU_MODE=bare-fallback' \
        'pci=nomsi uses the explicit IOMMU BARE fallback'
    require_log 'CANGYAO_GUEST_IO_IOMMU_GROUP_COUNT=0' \
        'the BARE fallback does not claim IOMMU isolation groups'
fi
require_log 'CANGYAO_GUEST_IO_VSERIAL_RX_BYTES=21' \
    'Linux received the exact 21-byte host payload over virtserialport'
require_log 'CANGYAO_GUEST_IO_VSERIAL_TX_BYTES=21' \
    'Linux sent the exact 21-byte reply over virtserialport'
require_log 'CANGYAO_GUEST_IO_VSERIAL_TOTAL_BYTES=42' \
    'Linux completed the 42-byte bidirectional virtserialport exchange'
require_log 'CANGYAO_GUEST_IO_CTUCAN_TX_BYTES=12' \
    'Linux transmitted the exact 12-byte CAN-FD payload through CTU core 0'
require_log 'CANGYAO_GUEST_IO_CTUCAN_RX_BYTES=12' \
    'Linux received the exact 12-byte CAN-FD payload through CTU core 1'
require_log 'CANGYAO_GUEST_IO_CTUCAN_PAYLOAD=43414E4759414F2D43414E21' \
    'CTU CAN-FD payload matched end to end across the shared QEMU can-bus'
require_log 'CANGYAO_GUEST_IO_TIMER_DELTA=[1-5]\b' \
    'CMSDK APB timer advanced across a two second sleep'
require_log 'CANGYAO_GUEST_IO_WDT_ARMED_STATE=active' 'SP805 watchdog arming'
require_log 'CANGYAO_GUEST_IO_WDT_DISARMED_STATE=inactive' \
    'SP805 watchdog magic-close disarm'
require_log 'CANGYAO_GUEST_IO_PWM_CHIPS=16' 'sixteen SiFive PWM chips'
require_log 'CANGYAO_GUEST_IO_PWM_PWMCMP0=0x0000FFFF' \
    'SiFive PWM compare-register write/read-back'
require_log 'CANGYAO_GUEST_IO_PWM_COUNT_DELTA=[1-9][0-9]*' \
    'SiFive PWM counter advanced while enabled'
require_log 'CANGYAO_GUEST_IO_PWM_CMP0IP=1' \
    'SiFive PWM compare-match interrupt pending (real data-path)'
require_log 'CANGYAO_GUEST_IO_GPIO_CHIPS=5' 'five SiFive GPIO banks'
for address in fd8a0000 fec20000 fec21000 fec22000 fec23000; do
    require_log "CANGYAO_GUEST_IO_GPIO_BANK_${address}_LINES=32" \
        "32 SiFive GPIO lines in bank $address"
done
require_log 'CANGYAO_GUEST_IO_GPIO0_VALUE=1' 'SiFive GPIO bank0 loopback high'
require_log 'CANGYAO_GUEST_IO_GPIO0_RISE_IP=1' 'SiFive GPIO bank0 rising-edge detect'
require_log 'CANGYAO_GUEST_IO_GPIO0_VALUE=0' 'SiFive GPIO bank0 loopback low'
require_log 'CANGYAO_GUEST_IO_GPIO0_FALL_IP=1' 'SiFive GPIO bank0 falling-edge detect'
for pin in 17 31; do
    require_log "CANGYAO_GUEST_IO_GPIO0_PIN${pin}_VALUE=1" \
        "SiFive GPIO bank0 pin $pin loopback high"
    require_log "CANGYAO_GUEST_IO_GPIO0_PIN${pin}_RISE_IP=1" \
        "SiFive GPIO bank0 pin $pin rising-edge detect"
    require_log "CANGYAO_GUEST_IO_GPIO0_PIN${pin}_VALUE=0" \
        "SiFive GPIO bank0 pin $pin loopback low"
    require_log "CANGYAO_GUEST_IO_GPIO0_PIN${pin}_FALL_IP=1" \
        "SiFive GPIO bank0 pin $pin falling-edge detect"
done
require_log 'CANGYAO_GUEST_IO_I2C3_EDID_HEADER=0x000xff0xff0xff0xff0xff0xff0x00' \
    'I2C3 EDID header read from the i2c-ddc slave'
require_log 'CANGYAO_GUEST_IO_SPI5_PERIPHID=00041022' \
    'PL022 PrimeCell identification registers read from the model'
require_log 'CANGYAO_GUEST_IO_SPI5_IRQ=[0-9]+' \
    'PL022 SPI controller interrupt mapped from the device tree'
require_log 'CANGYAO_GUEST_IO_SPI5_LOOPBACK=0x000000A50x0000005A0x0000003C0x000000C3' \
    'PL022 SPI loopback TX->RX round-trip (real data-path)'
require_log 'CANGYAO_GUEST_IO_DMA_SUMMARY=.*1 tests, 0 failures.*' \
    'PL330 dmatest memcpy through the DMAC microcode engine'
require_log 'CANGYAO_GUEST_IO_OTP_SERIAL=0x00000001' \
    'SiFive U74 OTP gated read of machine-fused serial'
require_log 'CANGYAO_GUEST_IO_OTP_SERIAL_COMP=0xFFFFFFFE' \
    'SiFive U74 OTP gated read of serial complement (guest never wrote it)'
require_log 'CANGYAO_GUEST_IO_ADC_HTR=0x00000FFF' 'ADC HTR reset value read'
require_log 'CANGYAO_GUEST_IO_ADC_DR_IDLE=0x00000000' \
    'ADC returns zero without a re-armed SWSTART (negative control)'
require_log 'CANGYAO_GUEST_IO_ADC_DR_DELTA1=7' \
    'ADC conversion engine advanced the result register by 7'
require_log 'CANGYAO_GUEST_IO_ADC_DR_DELTA2=7' \
    'ADC second conversion advanced the result register by 7'
require_log 'CANGYAO_GUEST_IO_TSADC_HTR=0x00000FFF' \
    'TS ADC HTR reset value read'
require_log 'CANGYAO_GUEST_IO_TSADC_DR_IDLE=0x00000000' \
    'TS ADC returns zero without a re-armed SWSTART'
require_log 'CANGYAO_GUEST_IO_TSADC_DR_DELTA1=7' \
    'TS ADC conversion engine advanced the result register by 7'
require_log 'CANGYAO_GUEST_IO_TSADC_DR_DELTA2=7' \
    'TS ADC second conversion advanced the result register by 7'
require_log 'CANGYAO_GUEST_IO_PVT_COUNT=6' \
    'six TMP105 PVT substitutes bound to Linux hwmon'
require_log 'CANGYAO_GUEST_IO_PVT_TEMPERATURES=25000,26000,27000,28000,29000,30000,' \
    'Linux read all six model-provided PVT temperatures over I2C'
require_log 'CANGYAO_GUEST_IO_RTC_NAME=rtc-pl031 ff000000.rtc' \
    'Linux bound the PL031 RTC driver'
require_log 'CANGYAO_GUEST_IO_RTC_DELTA=[1-4]\b' \
    'PL031 RTC advanced across a two second sleep'
require_log 'CANGYAO_GUEST_IO_EEPROM_PATH=/sys/bus/i2c/devices/6-0050/eeprom' \
    'Linux exposed the AT24C EEPROM nvmem file'
require_log 'CANGYAO_GUEST_IO_EEPROM_PAYLOAD=CANGYAO-EEPROM!' \
    'AT24C EEPROM Linux write/read round-trip'
require_log 'CANGYAO_GUEST_IO_EEPROM_BYTES=15' \
    'AT24C EEPROM moved and verified 15 payload bytes'
require_log 'CANGYAO_GUEST_IO_LED_DEVICE=/sys/class/leds/pca955x:cangyao:status0' \
    'Linux bound the PCA9552 status LED through I2C7'
require_log 'CANGYAO_GUEST_IO_LED_ON=1' \
    'PCA9552 LED brightness write/read round-trip high'
require_log 'CANGYAO_GUEST_IO_LED_OFF=0' \
    'PCA9552 LED brightness write/read round-trip low'
require_log 'CANGYAO_GUEST_IO_SPINOR_NAME=spi0.0' \
    'Linux bound the default W25Q64 through spi-nor'
require_log 'CANGYAO_GUEST_IO_SPINOR_SIZE=8388608' \
    'Linux reported the W25Q64 8 MiB array'
require_log 'CANGYAO_GUEST_IO_SPINOR_ERASESIZE=4096' \
    'Linux reported the W25Q64 4 KiB erase geometry'
require_log 'CANGYAO_GUEST_IO_SPINOR_PAYLOAD=CANGYAO-SPI-NOR!' \
    'W25Q64 Linux MTD write/read round-trip'
require_log 'CANGYAO_GUEST_IO_SPINOR_SHA256=a358abca4d1e4f76a13eaf287f026bb20a7282ca410ff18b51760b17e85b21d0' \
    'W25Q64 readback checksum matches the written payload'
require_log 'CANGYAO_GUEST_IO_DWC2_DEVICE=/dev/.*' \
    'SoC DWC2 USB storage block device discovered'
dwc2_backend_hash=$(sha256sum "$dwc2_disk")
[[ -n $dwc2_backend_hash ]] || fail "missing host DWC2 backend hash"
require_log "CANGYAO_GUEST_IO_DWC2_SHA256=${dwc2_backend_hash%% *}" \
    'SoC DWC2 host/guest checksum agreement'
require_log 'CANGYAO_GUEST_IO_DWC2_IRQ_DELTA=[1-9][0-9]*' \
    'SoC DWC2 positive IRQ count increase during transfer'
nvme_backend_hash=$(sha256sum "$nvme_disk")
[[ -n $nvme_backend_hash ]] || fail "missing host NVMe backend hash"
if [[ -z $p4_profile ]]; then
    require_log "CANGYAO_GUEST_IO_NVME_SHA256=${nvme_backend_hash%% *}" \
        'NVMe guest write/read and host backend checksum agreement'
    ufs_backend_hash=$(sha256sum "$ufs_disk")
    [[ -n $ufs_backend_hash ]] || fail "missing host UFS backend hash"
    require_log "CANGYAO_GUEST_IO_UFS_SHA256=${ufs_backend_hash%% *}" \
        'UFS guest write/read and host backend checksum agreement'
else
    require_log "CANGYAO_GUEST_IO_NVME_SHA256=${nvme_backend_hash%% *}" \
        'NVMe guest write/read and host backend checksum agreement'
fi
for ((attempt = 0; attempt < 80; attempt++)); do
    [[ -s $vserial_capture ]] && break
    sleep 0.1
done
cmp -s "$vserial_capture" \
    <(printf '%s%s' 'CANGYAO-GUEST-TO-HOST' 'CANGYAO-GUEST-TO-HOST') ||
    fail 'host did not receive both exact guest virtserialport replies'
if [[ -n $spiflash_wave ]]; then
    for entry in "${spiflash_entries[@]}"; do
        IFS=':' read -r sf_label sf_base sf_model sf_rdid sf_bytes <<<"$entry"
        require_log "CANGYAO_GUEST_IO_SPIFLASH_${sf_label}_RDID=$sf_rdid" \
            "$sf_model JEDEC RDID readback over PL022 at $sf_base"
    done
    require_log "CANGYAO_GUEST_IO_SPIFLASH_COUNT=${#spiflash_entries[@]}" \
        'every SPI-NOR model in this wave answered RDID'
    require_log 'CANGYAO_GUEST_PROBE_SPIFLASH_OK' 'guest SPIFLASH probe'
fi
if [[ -z $p4_profile || $p4_profile == baseline ]]; then
    require_log 'CANGYAO_GUEST_PROBE_PASS' 'QEMU guest probe pass sentinel'
fi
if [[ -n $p4_profile && $p4_profile != baseline ]]; then
    if [[ -n $p4_profile_disable ]]; then
        case $p4_profile:$p4_profile_disable in
        storage:scsi-media|network:netdev|input:feeder)
            profile_probe=${p4_profile^^}
            require_log "CANGYAO_GUEST_PROBE_PROFILE_${profile_probe}_FAIL" \
                "negative profile disable $p4_profile_disable"
            forbid_log "CANGYAO_GUEST_PROBE_PROFILE_${profile_probe}_OK=1" \
                "disabled $p4_profile profile unexpectedly passed"
            fail "profile disable $p4_profile_disable correctly rejected the datapath"
            ;;
        *) fail "unsupported profile disable: $p4_profile:$p4_profile_disable" ;;
        esac
    fi
    case $p4_profile:$p4_variant:$p4_profile_disable in
    storage:scsi-pci:)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_STORAGE_OK' 'storage SCSI-PCI datapath probe'
        require_log 'CANGYAO_P4_STORAGE_PAYLOAD=CANGYAO-PROFILE-SCSI!' 'SCSI-PCI guest payload'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[1-9][0-9]*' 'SCSI-PCI positive IRQ delta'
        backend_hash=$(sha256sum "$profile_media_dir/scsi.raw")
        require_log "CANGYAO_P4_STORAGE_SCSI_PCI_MEDIA=${backend_hash%% *}" 'SCSI-PCI host media hash' 2>/dev/null || \
            true
        ;;
    storage:scsi-hd:)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_STORAGE_OK' 'SCSI-HD child datapath probe'
        require_log 'CANGYAO_P4_STORAGE_PAYLOAD=CANGYAO-PROFILE-SCSI!' 'SCSI-HD guest payload'
        require_log 'CANGYAO_P4_STORAGE_PAYLOAD=CANGYAO-PROFILE-SCSI!' \
            'SCSI-HD child payload claim'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[1-9][0-9]*' 'SCSI-HD positive IRQ delta'
        ;;
    storage:core:)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_STORAGE_OK' 'virtio-SCSI core datapath probe'
        require_log 'CANGYAO_P4_STORAGE_CORE_PROTOCOL=virtio_scsi' 'virtio-SCSI core protocol'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[1-9][0-9]*' 'virtio-SCSI core IRQ delta'
        ;;
    storage:uas:)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_STORAGE_OK' 'USB UAS datapath probe'
        require_log 'CANGYAO_P4_STORAGE_UAS_MEDIA=[0-9a-f]{64}' 'USB UAS media checksum'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[0-9]+' 'USB UAS IRQ observation'
        ;;
    network:*)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_NETWORK_OK' 'network profile datapath probe'
        require_log 'CANGYAO_P4_NETWORK_RX_BYTES=[1-9][0-9]*' 'network positive RX delta'
        require_log 'CANGYAO_P4_NETWORK_TX_BYTES=[1-9][0-9]*' 'network positive TX delta'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[1-9][0-9]*' 'network positive IRQ delta'
        forbid_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=(-[0-9]+|0)' \
            'network profile non-positive IRQ delta'
        ;;
    input:*)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_INPUT_READY=1' 'input profile readiness probe'
        case "$p4_variant" in
        *keyboard*|usb-kbd) input_tuple=EV_KEY ;;
        *mouse*) input_tuple=EV_REL ;;
        *) fail "unsupported input profile variant: $p4_variant" ;;
        esac
        require_log "CANGYAO_P4_INPUT_TUPLE=${input_tuple}:binary:[1-9][0-9]*" \
            'Linux input event binary payload'
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_INPUT_OK' 'input profile datapath probe'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[1-9][0-9]*' 'input positive IRQ delta'
        forbid_log 'CANGYAO_P4_INPUT_TUPLE=(EV_KEY|EV_REL):binary:0' 'empty input event payload'
        ;;
    external:vhost-user-blk:)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_EXTERNAL_OK' 'vhost-user-blk datapath probe'
        require_log 'CANGYAO_P4_EXTERNAL_VHOST_ROUNDTRIP=[0-9a-f]{64}' 'vhost-user-blk guest roundtrip'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[1-9][0-9]*' 'vhost-user-blk positive IRQ delta'
        ;;
    external:9p:)
        require_log 'CANGYAO_GUEST_PROBE_PROFILE_EXTERNAL_OK' '9p datapath probe'
        require_log 'CANGYAO_P4_EXTERNAL_9P_ROUNDTRIP=CANGYAO-9P-HOST.*/GUEST-ROUNDTRIP' '9p guest roundtrip'
        require_log 'CANGYAO_P4_PROFILE_IRQ_DELTA=[1-9][0-9]*' '9p positive IRQ delta'
        ;;
    esac
    resolve_profile_run_identity
    if [[ $interrupt_mode == normal ]]; then
        emit_profile_claims
    fi
    forbid_log '^CANGYAO_[A-Z0-9_]*FAIL(=[^[:space:]]*)?\r?$' \
        'profile guest emitted a failure evidence marker'
fi
forbid_log 'Kernel panic|Initramfs unpacking failed' 'kernel reported a fatal boot error'
forbid_log "can't open /dev/null" 'Buildroot devtmpfs setup failed'
forbid_log 'wait_iface: exit status 1' 'unavailable Ethernet startup attempted'
forbid_log 'of_irq_parse_pci: failed' 'PCIe INTx device-tree route failed'
forbid_log 'macb .*failed to get pclk|macb .*probe with driver.*failed' \
    'GEM device-tree clock description failed'

if [[ $p4_extended_io == 1 ]]; then
    durable_boot_log=$boot_log
    {
        printf 'run_id=%s\n' "$run_id"
        printf 'mode=%s\n' "$p4_extended_io_mode"
        printf 'disabled_backend=%s\n' "${p4_extended_io_disabled_backend:-none}"
        printf 'qemu=%s\n' "$(sha256sum "$qemu_bin")"
        printf 'opensbi=%s\n' "$(sha256sum "$opensbi_bin")"
        printf 'uboot=%s\n' "$(sha256sum "$uboot_bin")"
        printf 'kernel=%s\n' "$(sha256sum "$kernel_image")"
        printf 'initrd=%s\n' "$(sha256sum "$initrd_image")"
        printf 'ahci=%s\n' "$(sha256sum "$ahci_disk")"
        printf 'sdhci0=%s\n' "$(sha256sum "$sdhci0_disk")"
        printf 'usb=%s\n' "$(sha256sum "$usb_disk")"
        printf 'nvme=%s\n' "$(sha256sum "$nvme_disk")"
        printf 'ufs=%s\n' "$(sha256sum "$ufs_disk")"
        printf 'audio_wav=%s\n' "$(sha256sum "$audio_wav")"
        printf 'boot_log=%s\n' "$(sha256sum "$durable_boot_log")"
        printf 'qom_log=%s\n' "$(sha256sum "$qom_log")"
        printf 'network_log=%s\n' "$(sha256sum "$p4_extended_io_network_log")"
    } >"$p4_extended_io_run_dir/artifacts.sha256"

    if [[ -n $p4_extended_io_disabled_backend ]]; then
        case $p4_extended_io_disabled_backend in
        GEM0) failed_probe=GEM0_IO ;;
        GEM1) failed_probe=GEM1_IO ;;
        AHCI) failed_probe=AHCI_IO ;;
        SDHCI0) failed_probe=SDHCI0_IO ;;
        USB) failed_probe=USB_IO ;;
        VBLK) failed_probe=VBLK_IO ;;
        VNET) failed_probe=VNET_IO ;;
        XHCI2) failed_probe=XHCI2_IO ;;
        E1000E) failed_probe=E1000E_IO ;;
        esac
        require_log "CANGYAO_GUEST_PROBE_${failed_probe}_FAIL" \
            "guest rejection when $p4_extended_io_disabled_backend backend is detached"
        require_log 'CANGYAO_GUEST_IO_FAIL' 'guest I/O failure sentinel for detached backend'
        if rg -q 'CANGYAO_GUEST_IO_PASS' "$boot_log"; then
            fail "detached $p4_extended_io_disabled_backend backend unexpectedly passed guest I/O"
        fi
        for probe in GEM0_IO GEM1_IO AHCI_IO SDHCI0_IO USB_IO \
                     VBLK_IO VNET_IO TABLET_IO PCIE_HOTPLUG_IO XHCI2_IO E1000E_IO; do
            if [[ $probe != "$failed_probe" ]]; then
                require_log "CANGYAO_GUEST_PROBE_${probe}_OK" \
                    "guest $probe data-path probe while $p4_extended_io_disabled_backend is detached"
            fi
        done
        printf 'Cangyao P4 extended-I/O negative verification passed: %s backend detached and rejected by guest (QEMU only).\n' \
            "$p4_extended_io_disabled_backend"
        exit 0
    fi

    for probe in GEM0_IO GEM1_IO AHCI_IO SDHCI0_IO USB_IO \
                 VBLK_IO VNET_IO TABLET_IO PCIE_HOTPLUG_IO XHCI2_IO E1000E_IO; do
        require_log "CANGYAO_GUEST_PROBE_${probe}_OK" "guest $probe data-path probe"
    done
    require_log 'CANGYAO_GUEST_IO_PASS' 'guest I/O pass sentinel'
    require_log 'CANGYAO_GUEST_IO_GEM0_GATEWAY=10.0.2.2' \
        'GEM0 QEMU user-network gateway transfer'
    require_log 'CANGYAO_GUEST_IO_GEM0_CONTROLLER=/sys/bus/platform/devices/fe1b0000.ethernet' \
        'GEM0 guest controller mapping'
    require_log 'CANGYAO_GUEST_IO_GEM0_BYTES_DELTA=[1-9][0-9]*' \
        'GEM0 positive transfer byte increase'
    require_log 'CANGYAO_GUEST_IO_GEM1_GATEWAY=10.0.3.2' \
        'GEM1 QEMU user-network gateway transfer'
    require_log 'CANGYAO_GUEST_IO_GEM1_CONTROLLER=/sys/bus/platform/devices/fe1c0000.ethernet' \
        'GEM1 guest controller mapping'
    require_log 'CANGYAO_GUEST_IO_GEM1_BYTES_DELTA=[1-9][0-9]*' \
        'GEM1 positive transfer byte increase'
    # Catalog wire-in (#3) data-path assertions.
    require_log 'CANGYAO_GUEST_IO_VBLK_DEVICE=/dev/.*' \
        'virtio-blk-pci guest block device'
    require_log 'CANGYAO_GUEST_IO_VBLK_IRQ_BDF=00:06.0' \
        'virtio-blk-pci BDF discovered by the guest'
    require_log 'CANGYAO_GUEST_IO_VBLK_IRQ_DELTA=[1-9][0-9]*' \
        'virtio-blk-pci positive IRQ count increase'
    require_log 'CANGYAO_GUEST_IO_VNET_INTERFACE=.*' \
        'virtio-net-pci guest interface'
    require_log 'CANGYAO_GUEST_IO_VNET_GATEWAY=10.0.4.2' \
        'virtio-net-pci gateway transfer'
    require_log 'CANGYAO_GUEST_IO_VNET_BYTES_DELTA=[1-9][0-9]*' \
        'virtio-net-pci positive transfer byte increase'
    require_log 'CANGYAO_GUEST_IO_VRNG_CURRENT=virtio_rng.0' \
        'virtio-rng-pci is the active hardware RNG'
    require_log 'CANGYAO_GUEST_IO_VRNG_BYTES=32' \
        'virtio-rng-device returned the requested 32 bytes'
    require_log 'CANGYAO_GUEST_IO_VRNG_NONZERO=1' \
        'virtio-rng-pci produced non-zero entropy'
    require_log 'CANGYAO_GUEST_IO_TABLET_EVENT_COUNT=3' \
        'virtio-tablet-pci delivered the two coordinates and synchronization event'
    require_log 'CANGYAO_GUEST_IO_TABLET_ABS_X=20000' \
        'virtio-tablet-pci delivered the injected absolute X coordinate'
    require_log 'CANGYAO_GUEST_IO_TABLET_ABS_Y=400' \
        'virtio-tablet-pci delivered the injected absolute Y coordinate'
    require_log 'CANGYAO_GUEST_IO_PCIE_HOTPLUG_ADD_BDF=01:00.0' \
        'Linux enumerated and bound the hot-added endpoint below root port 0'
    require_log 'CANGYAO_GUEST_IO_PCIE_HOTPLUG_REMOVED=1' \
        'Linux removed the endpoint after the QMP unplug request'
    require_log 'CANGYAO_GUEST_IO_PCIE_HOTPLUG_READD_BDF=01:00.0' \
        'Linux re-enumerated the endpoint in the same root-port slot'
    require_log 'CANGYAO_GUEST_IO_PCIE_HOTPLUG_LIFECYCLE=add-remove-readd' \
        'complete PCIe native hotplug lifecycle'
    require_log 'CANGYAO_GUEST_IO_XHCI2_BDF=00:09.0' \
        'second (nec-usb-xhci) XHCI BDF discovered by the guest'
    require_log 'CANGYAO_GUEST_IO_XHCI2_DEVICE=/dev/.*' \
        'second XHCI USB storage block device discovered'
    require_log 'CANGYAO_GUEST_IO_XHCI2_IRQ_BDF=00:09.0' \
        'second XHCI IRQ evidence bound to its BDF'
    require_log 'CANGYAO_GUEST_IO_XHCI2_IRQ_DELTA=[1-9][0-9]*' \
        'second XHCI positive IRQ count increase'
    require_log 'CANGYAO_GUEST_IO_E1000E_INTERFACE=.*' \
        'e1000e guest interface'
    require_log 'CANGYAO_GUEST_IO_E1000E_GATEWAY=10.0.5.2' \
        'e1000e gateway transfer'
    require_log 'CANGYAO_GUEST_IO_E1000E_BYTES_DELTA=[1-9][0-9]*' \
        'e1000e positive transfer byte increase'
    require_log 'CANGYAO_GUEST_IO_AHCI_DEVICE=/dev/.*' 'AHCI guest block-device discovery'
    require_log 'CANGYAO_GUEST_IO_SDHCI0_DEVICE=/dev/.*' 'SDHCI0 guest block-device discovery'
    require_log 'CANGYAO_GUEST_IO_USB_XHCI_BDF=00:01.0' \
        'first XHCI BDF discovered by the guest'
    require_log 'CANGYAO_GUEST_IO_USB_DEVICE=/dev/.*' 'USB guest block-device discovery'
    for backend in AHCI SDHCI0 USB VBLK XHCI2; do
        case $backend in
        AHCI) backend_file=$ahci_disk ;;
        SDHCI0) backend_file=$sdhci0_disk ;;
        USB) backend_file=$usb_disk ;;
        VBLK) backend_file=$vblk_disk ;;
        XHCI2) backend_file=$usb2_disk ;;
        esac
        backend_hash=$(sha256sum "$backend_file")
        [[ -n $backend_hash ]] || fail "missing host $backend backend hash"
        require_log "CANGYAO_GUEST_IO_${backend}_SHA256=${backend_hash%% *}" \
            "guest/host $backend checksum agreement"
    done
    if [[ $p4_extended_io_mode == normal ]]; then
        require_log 'CANGYAO_GUEST_IO_PCIE_HOTPLUG_MODE=native-irq' \
            'normal PCIe hotplug uses the native port-service IRQ path'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_BAD_TLP_DELTA=[1-9][0-9]*' \
            'Linux counted the injected correctable Bad TLP on the endpoint'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_ROOT_COR_DELTA=[1-9][0-9]*' \
            'Linux counted the ERR_COR message at root port 0'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_ENDPOINT_ALIVE=1' \
            'the endpoint remained bound and config-readable after the correctable event'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_DELIVERY=correctable-bad-tlp' \
            'controlled PCIe AER delivery classification'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_UNSUP_DELTA=[1-9][0-9]*' \
            'Linux counted the injected uncorrectable Unsupported Request'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_ROOT_NONFATAL_DELTA=[1-9][0-9]*' \
            'Linux counted ERR_NONFATAL at root port 1'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_NONFATAL_RECOVERY=successful' \
            'Linux completed PCIe Non-Fatal recovery'
        require_log 'CANGYAO_GUEST_IO_PCIE_AER_NONFATAL_BYTES_DELTA=[1-9][0-9]*' \
            'e1000e transferred data after Non-Fatal recovery'
        require_log 'CANGYAO_GUEST_IO_PCIE_DPC_DLP_DELTA=[0-9]+' \
            'guest recorded the endpoint DLP counter delta after DPC recovery'
        require_log 'CANGYAO_GUEST_IO_PCIE_DPC_EVENT_DELTA=[1-9][0-9]*' \
            'Linux DPC service received the ERR_FATAL containment event'
        require_log 'CANGYAO_GUEST_IO_PCIE_DPC_ROOT_FATAL_DELTA=0' \
            'DPC exclusively owned Fatal recovery without a duplicate AER Root Fatal event'
        require_log 'CANGYAO_GUEST_IO_PCIE_DPC_RECOVERY=successful' \
            'Linux completed PCIe DPC recovery'
        require_log 'CANGYAO_GUEST_IO_PCIE_DPC_BYTES_DELTA=[1-9][0-9]*' \
            'e1000e transferred data after DPC recovery'
        rg -q 'OK id: cangyao-hotplug-rng-readd root bus:' "$tablet_qmp_log" || \
            fail 'QMP evidence lacks successful AER injection response'
        rg -q 'OK id: cangyao-e1000e-aer-dev root bus:' "$tablet_qmp_log" || \
            fail 'QMP evidence lacks successful Non-Fatal AER injection response'
        [[ $(rg -c 'OK id: cangyao-e1000e-aer-dev root bus:' "$tablet_qmp_log" || true) -ge 2 ]] || \
            fail 'QMP evidence lacks successful Fatal AER injection response'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_MODE=MSI-X' \
            'normal XHCI MSI-X transfer'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_BDF=00:01.0' \
            'MSI-X IRQ evidence bound to first XHCI BDF'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_SOURCE=MSI_X_PCI_SYSFS' \
            'MSI-X IRQ source from first XHCI PCI sysfs device'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_SYSFS_PATH=/sys/bus/pci/devices/0000:00:01.0/msi_irqs' \
            'first XHCI MSI-X IRQ sysfs path'
        require_log 'CANGYAO_GUEST_IO_USB_IRQS=[1-9][0-9]*( [1-9][0-9]*)*' \
            'first XHCI MSI-X Linux IRQ list'
        require_log 'CANGYAO_GUEST_IO_VBLK_IRQ_MODE=MSI-X' \
            'normal virtio-blk-pci MSI-X transfer'
        require_log 'CANGYAO_GUEST_IO_XHCI2_IRQ_MODE=MSI-X' \
            'normal second XHCI MSI-X transfer'
    else
        require_log 'CANGYAO_GUEST_IO_PCIE_HOTPLUG_MODE=polling' \
            'pci=nomsi PCIe hotplug uses the explicit pciehp polling fallback'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_MODE=INTx' \
            'pci=nomsi XHCI INTx transfer'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_BDF=00:01.0' \
            'INTx IRQ evidence bound to first XHCI BDF'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_SOURCE=INTX_PCI_SYSFS' \
            'INTx IRQ source from first XHCI PCI sysfs device'
        require_log 'CANGYAO_GUEST_IO_USB_IRQ_SYSFS_PATH=/sys/bus/pci/devices/0000:00:01.0/irq' \
            'first XHCI INTx IRQ sysfs path'
        require_log 'CANGYAO_GUEST_IO_USB_IRQS=[1-9][0-9]*( [1-9][0-9]*)*' \
            'first XHCI INTx Linux IRQ number'
        require_log 'CANGYAO_GUEST_IO_VBLK_IRQ_MODE=INTx' \
            'pci=nomsi virtio-blk-pci INTx transfer'
        require_log 'CANGYAO_GUEST_IO_XHCI2_IRQ_MODE=INTx' \
            'pci=nomsi second XHCI INTx transfer'
    fi
    require_log 'CANGYAO_GUEST_IO_USB_BLOCK_SYSFS_PATH=.*/0000:00:01.0/.*' \
        'USB storage block path under first XHCI BDF'
    require_log 'CANGYAO_GUEST_IO_USB_IRQ_RAW_BEFORE=.*[0-9]+:.*' \
        'raw first-XHCI IRQ line before USB transfer'
    require_log 'CANGYAO_GUEST_IO_USB_IRQ_RAW_AFTER=.*[0-9]+:.*' \
        'raw first-XHCI IRQ line after USB transfer'
    require_log 'CANGYAO_GUEST_IO_USB_IRQ_DELTA=[1-9][0-9]*' \
        'positive first-XHCI IRQ count increase during USB transfer'
    printf 'Cangyao P4 extended-I/O verification passed (%s, QEMU only).\n' \
        "$p4_extended_io_mode"
fi

#
# The two modes prove different things and must not be confused for each
# other: the maturity boot is evidence about the machine's own generated FDT,
# the compat boot only shows an external DTB is still accepted.
#
if [[ $p4_dtb_compat == 1 ]]; then
    : >"$p4_run_dir/P4_DTB_COMPAT"
    printf 'Cangyao P4 DTB-compat verification passed (static -dtb at %s, QEMU only).\n' \
        "$ram_size"
else
    : >"$p4_run_dir/P4_MATURITY_BOOT"
    printf 'Cangyao P4 maturity verification passed (QEMU-generated FDT, no -dtb; QEMU only).\n'
fi

# Bind the boot log to the binary that wrote it.  The matrix gate redeems the
# token-bearing guest_driver_datapath claims out of this file only against a log whose
# sidecar names the QEMU under test.
profile_producer=check-cangyao-p4.sh
if [[ -n $p4_profile && $p4_profile != baseline ]]; then
    profile_producer=check-cangyao-p4-profiles.sh
    export CANGYAO_P4_PROFILE CANGYAO_P4_VARIANT
    export CANGYAO_P4_INTERRUPT_MODE=$interrupt_mode
    export CANGYAO_P4_RUN_IDENTITY=$profile_run_identity
fi
"$script_dir/cangyao-evidence-provenance.sh" \
    "$boot_log" "$qemu_bin" "$profile_producer"
