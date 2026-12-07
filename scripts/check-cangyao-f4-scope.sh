#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
qemu_root=$(cd "$script_dir/.." && pwd)

usage()
{
    printf 'usage: %s --finalize RUN_DIR QEMU | --verify RUN_DIR QEMU | --self-test\n' \
        "${0##*/}" >&2
}

fail()
{
    printf 'F4 scope contract: %s\n' "$*" >&2
    exit 1
}

sha256()
{
    sha256sum -- "$1" | awk '{ print $1 }'
}

field()
{
    awk -F '\t' -v key="$1" '$1 == key { print $2; exit }' "$2"
}

regular_file()
{
    [[ -f $1 && ! -L $1 && -s $1 ]]
}

safe_relative()
{
    local path=$1
    [[ -n $path && $path != /* && $path != *$'\t'* && $path != *$'\n'* &&
       $path != *'..'* ]]
}

under_run()
{
    local run_dir=$1 path=$2 resolved
    safe_relative "$path" || return 1
    resolved=$(readlink -f -- "$run_dir/$path") || return 1
    [[ $resolved == "$run_dir/$path" ]]
}

require_mode_400()
{
    regular_file "$1" || return 1
    [[ $(stat -c '%a' -- "$1") == 400 ]]
}

require_log_binding()
{
    local run_dir=$1 qemu=$2 log=$3 provenance=$4 qemu_sha log_sha declared

    regular_file "$log" && regular_file "$provenance" || return 1
    qemu_sha=$(sha256 "$qemu")
    log_sha=$(sha256 "$log")
    [[ $(field qemu_sha256 "$provenance") == "$qemu_sha" ]] || return 1
    [[ $(field log_sha256 "$provenance") == "$log_sha" ]] || return 1
    declared=$(field qemu_path "$provenance")
    [[ -n $declared && $(readlink -f -- "$declared") == "$qemu" ]] || return 1
    declared=$(field producer_path "$provenance")
    [[ -n $declared && $declared == "$qemu_root/"* &&
       -f $declared && ! -L $declared ]] || return 1
    [[ $(sha256 "$declared") == "$(field producer_sha256 "$provenance")" ]] || return 1
}

producer_identity_binding_valid()
{
    local identity=$1 provenance=$2
    case $identity in
    emmc-linux-pci|emmc-linux-native|emmc-uboot|bsp-autoboot|bsp-disk-root)
        [[ $(field producer_identity "$provenance") == "$identity" ]]
        ;;
    *) return 0 ;;
    esac
}

producer_identity_valid()
{
    local identity=$1 role=$2 profile=$3 variant=$4
    case $identity in
    p3)
        [[ $role == p3 && $profile == - && $variant == - ]]
        ;;
    baseline-normal)
        [[ $role == p4 && $profile == baseline && $variant == normal ]]
        ;;
    baseline-nomsi)
        [[ $role == p4 && $profile == baseline && $variant == nomsi ]]
        ;;
    emmc-linux-pci)
        [[ $role == emmc && $profile == emmc && $variant == pci ]]
        ;;
    emmc-linux-native)
        [[ $role == emmc && $profile == emmc && $variant == native ]]
        ;;
    emmc-uboot)
        [[ $role == emmc && $profile == emmc && $variant == uboot ]]
        ;;
    bsp-autoboot)
        [[ $role == bsp && $profile == autoboot && $variant == initramfs ]]
        ;;
    bsp-disk-root)
        [[ $role == bsp && $profile == disk-root && $variant == ext4 ]]
        ;;
    p4-dtb-compat)
        [[ $role == p4-dtb-compat && $profile == compatibility && $variant == dtb ]]
        ;;
    external-vhost-user-fs)
        [[ $role == external && $profile == external && $variant == vhost-user-fs ]]
        ;;
    external-vhost-user-vsock)
        [[ $role == external && $profile == external && $variant == vhost-user-vsock ]]
        ;;
    external-vhost-user-rng)
        [[ $role == external && $profile == external && $variant == vhost-user-rng ]]
        ;;
    external-vhost-user-scsi)
        [[ $role == external && $profile == external && $variant == vhost-user-scsi ]]
        ;;
    external-vhost-user-snd)
        [[ $role == external && $profile == external && $variant == vhost-user-snd ]]
        ;;
    external-vhost-user-gpio)
        [[ $role == external && $profile == external && $variant == vhost-user-gpio ]]
        ;;
    external-vhost-user-i2c)
        [[ $role == external && $profile == external && $variant == vhost-user-i2c ]]
        ;;
    external-vhost-user-spi)
        [[ $role == external && $profile == external && $variant == vhost-user-spi ]]
        ;;
    *)
        [[ $role == p4 && $profile =~ ^(storage|network|input|external)$ &&
           -n $variant && $identity == "$profile"-* ]]
        ;;
    esac
}

run_metadata_valid()
{
    local run_dir=$1 immutable=$2 manifest=$3
    [[ $(field run_dir "$immutable") == "$run_dir" &&
       $(field run_identity "$manifest") == "$(basename -- "$run_dir")" ]]
}

resource_contract_valid()
{
    local record=$1 expected_identity=$2 sidecar=${1}.provenance leaf_dir leaf_base run_id record_identity journal manifest checksum
    local run_dir_fd journal_fd journal_flags run_media_dir run_media_cleanup
    local run_media_basename run_media_dir_fd run_media_dir_flags
    local record_sha journal_sha final_count cleanup_post_count cleanup_post_status
    local artifact expected actual

    leaf_dir=$(dirname -- "$record")
    leaf_base=$(basename -- "$leaf_dir")
    journal=$leaf_dir/profile-media-lifecycle.tsv
    manifest=$leaf_dir/resource-manifest.tsv
    checksum=$manifest.sha256
    for artifact in "$record" "$sidecar" "$journal" "$manifest" "$checksum"; do
        regular_file "$artifact" || return 1
    done
    [[ $(stat -c '%a' -- "$record") == 400 &&
       $(stat -c '%a' -- "$sidecar") == 400 &&
       $(stat -c '%a' -- "$manifest") == 400 &&
       $(stat -c '%a' -- "$checksum") == 400 ]] || return 1
    [[ $(head -n1 "$record") == '# cangyao-f4-resource-final-v1' &&
       $(head -n1 "$sidecar") == '# cangyao-f4-resource-sidecar-v1' &&
       $(head -n1 "$manifest") == '# cangyao-f4-resource-manifest-v1' ]] || return 1

    run_id=$(field run_id "$record")
    record_identity=$(field run_identity "$record")
    [[ -n $run_id && $run_id == "${leaf_base%%.*}" &&
       ( $record_identity == "$run_id" || $record_identity == "$expected_identity" ) &&
       $(field run_identity "$sidecar") == "$record_identity" ]] || return 1
    [[ $(field original_status "$record") == 0 &&
       $(field cleanup_status "$record") == 0 &&
       $(field original_status "$sidecar") == 0 &&
       $(field cleanup_status "$sidecar") == 0 ]] || return 1
    [[ $(field journal_path "$record") == "$journal" &&
       $(readlink -f -- "$(field journal_path "$record")") == "$journal" ]] || return 1

    run_dir_fd=$(field run_dir_fd "$record")
    journal_fd=$(field journal_fd "$record")
    journal_flags=$(field journal_flags "$record")
    [[ $run_dir_fd =~ ^[0-9]+$ && $journal_fd =~ ^[0-9]+$ &&
       $journal_flags =~ ^[0-7]+$ && $run_dir_fd != "$journal_fd" ]] || return 1
    (( (8#$journal_flags & 8#2000) == 8#2000 )) || return 1

    run_media_dir=$(field run_media_dir "$record")
    run_media_cleanup=$(field run_media_cleanup "$record")
    run_media_basename=${run_media_dir##*/}
    run_media_dir_fd=$(field run_media_dir_fd "$record")
    run_media_dir_flags=$(field run_media_dir_flags "$record")
    [[ $run_media_dir == /* && $run_media_basename == cyp4-m.* &&
       $run_media_dir_fd =~ ^[0-9]+$ && $run_media_dir_flags =~ ^[0-7]+$ &&
       $run_media_cleanup == removed && ! -e $run_media_dir &&
       ! -L $run_media_dir ]] || return 1

    for artifact in spiflash extended qom extended_stream; do
        local path_key=${artifact}_media_dir cleanup_key=${artifact}_media_cleanup path cleanup
        [[ $artifact != qom ]] || { path_key=qom_monitor_dir; cleanup_key=qom_monitor_cleanup; }
        [[ $artifact != extended_stream ]] || { path_key=extended_stream_dir; cleanup_key=extended_stream_cleanup; }
        path=$(field "$path_key" "$record")
        cleanup=$(field "$cleanup_key" "$record")
        if [[ $path == - ]]; then
            [[ $cleanup == not-created ]] || return 1
        else
            [[ $path == /* && $cleanup == removed && ! -e $path && ! -L $path ]] || return 1
        fi
    done

    record_sha=$(sha256 "$record")
    journal_sha=$(sha256 "$journal")
    [[ $(field record_sha256 "$sidecar") == "$record_sha" &&
       $(field journal_sha256 "$sidecar") == "$journal_sha" &&
       $(sha256 "$manifest") == "$(awk '{ print $1 }' "$checksum")" ]] || return 1

    final_count=$(awk -F '\t' '$1 == "final" { count++; line = NR } END { print count "+" line "+" NR }' "$journal")
    IFS=+ read -r final_count final_line total_lines <<<"$final_count"
    [[ $final_count == 1 && $final_line == "$total_lines" ]] || return 1
    cleanup_post_count=$(awk -F '\t' '$1 == "cleanup_post" { count++; status = $27 } END { print count "+" status }' "$journal")
    IFS=+ read -r cleanup_post_count cleanup_post_status <<<"$cleanup_post_count"
    if [[ $cleanup_post_count == 1 ]]; then
        [[ $cleanup_post_status == removed* ]] || return 1
    else
        [[ -z $cleanup_post_count ]] || return 1
        if ! awk -F '\t' '$1 == "helper_started" || $1 == "cleanup_pre" { found = 1 } END { exit found }' "$journal"; then
            return 1
        fi
    fi

    LC_ALL=C awk -F '\t' -v leaf="$leaf_dir" '
        NR <= 2 { next }
        {
            seen++
            if ($4 !~ /^[0-9]+$/ || $10 != "directory" || $11 !~ /^[0-7]+$/ ||
                $16 != "regular file" || $17 !~ /^[0-7]+$/) bad=1
            if ($20 == "" || $20 == "-") {
                if ($18 != "-" || $19 != "-") bad=1
            } else {
                prefix=leaf "/profile-media."
                suffix=substr($20, length(prefix) + 1)
                if (index($20, prefix) != 1 || suffix == "" || suffix ~ /\// ||
                    ($18 != "-" && $18 !~ /^[0-9]+$/) || $19 !~ /^[0-7]+$/) bad=1
                if (media_fd == "") media_fd=$18
            }
            if ($26 != "" && $26 != "-") {
                count=split($26, children, ",")
                for (i=1; i<=count; i++) {
                    separator=index(children[i], "\\|")
                    child=separator ? substr(children[i], 1, separator - 1) : children[i]
                    if (index(child, $20 "/") != 1) bad=1
                }
            }
            if ($30 == "" || $30 == "-") {
                if (($28 != "" && $28 != "-") || ($29 != "" && $29 != "-") ||
                    ($31 != "" && $31 != "-") || ($32 != "" && $32 != "-") ||
                    ($33 != "" && $33 != "-") || ($34 != "" && $34 != "-")) bad=1
            } else {
                expected="/proc/" $4 "/fd/" media_fd "/vhost.sock"
                if ($28 !~ /^[0-9]+$/ || $29 !~ /^[0-7]+$/ || $30 != expected ||
                    $33 != "socket" || $31 !~ /^[0-9]+$/ || $32 !~ /^[0-9]+$/ ||
                    $34 !~ /^[0-7]+$/) bad=1
            }
        }
        END { exit (seen && !bad) ? 0 : 1 }
    ' "$journal" || return 1

    while IFS=$'\t' read -r artifact expected; do
        [[ $artifact == artifact || -z $artifact ]] && continue
        [[ $artifact != /* && $artifact != *..* && $artifact != *'/'* ]] || return 1
        [[ -f $leaf_dir/$artifact && ! -L $leaf_dir/$artifact ]] || return 1
        actual=$(sha256 "$leaf_dir/$artifact")
        [[ $actual == "$expected" ]] || return 1
    done < <(tail -n +3 "$manifest")
}

declare -a entry_id entry_role entry_profile entry_variant entry_log
declare -a entry_resource entry_resource_sidecar
self_test_tmp=

add_entry()
{
    local id=$1 role=$2 profile=$3 variant=$4 log=$5 resource=$6
    local i
    for i in "${!entry_id[@]}"; do
        [[ ${entry_id[$i]} != "$id" ]] || fail "duplicate canonical producer identity: $id"
    done
    entry_id+=("$id")
    entry_role+=("$role")
    entry_profile+=("$profile")
    entry_variant+=("$variant")
    entry_log+=("$log")
    entry_resource+=("$resource")
    if [[ $resource == - ]]; then
        entry_resource_sidecar+=("-")
    else
        entry_resource_sidecar+=("$resource.provenance")
    fi
}

collect_entries()
{
    local run_dir=$1 log id profile variant leaf
    local -a logs
    entry_id=(); entry_role=(); entry_profile=(); entry_variant=(); entry_log=()
    entry_resource=(); entry_resource_sidecar=()

    log=$run_dir/spi-nor-jedec-readback.log
    add_entry p3 p3 - - "$log" -

    mapfile -t logs < <(find "$run_dir/linux-bsp/p4-runs" -mindepth 2 -maxdepth 2 \
        -type f -name boot.log -print 2>/dev/null | sort)
    ((${#logs[@]} == 2)) || fail "expected two Linux-BSP P4 claim logs, got ${#logs[@]}"
    for log in "${logs[@]}"; do
        if rg -q '^CANGYAO_GUEST_PROBE_CMDLINE=.*pci=nomsi' "$log"; then
            add_entry baseline-nomsi p4 baseline nomsi "$log" "$(dirname "$log")/resource-final-record.tsv"
        else
            add_entry baseline-normal p4 baseline normal "$log" "$(dirname "$log")/resource-final-record.tsv"
        fi
    done

    mapfile -t logs < <(find "$run_dir/p4-profiles" -mindepth 3 -maxdepth 3 \
        -type f -name boot.log -print 2>/dev/null | sort)
    ((${#logs[@]} == 16)) || fail "expected sixteen P4 profile logs, got ${#logs[@]}"
    for log in "${logs[@]}"; do
        id=$(field run_identity "$log.provenance")
        profile=$(field profile "$log.provenance")
        variant=$(field variant "$log.provenance")
        [[ -n $id && -n $profile && -n $variant ]] ||
            fail "profile log has incomplete identity: $log"
        add_entry "$id" p4 "$profile" "$variant" "$log" \
            "$(dirname "$log")/resource-final-record.tsv"
    done

    mapfile -t logs < <(find "$run_dir/dtb-compat-runs" -mindepth 2 -maxdepth 2 \
        -type f -name boot.log -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one DTB compatibility log, got ${#logs[@]}"
    add_entry p4-dtb-compat p4-dtb-compat compatibility dtb "${logs[0]}" \
        "$(dirname "${logs[0]}")/resource-final-record.tsv"

    mapfile -t logs < <(find "$run_dir/vhost-user-fs" -mindepth 2 -maxdepth 2 \
        -type f -name serial.log -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-fs log, got ${#logs[@]}"
    add_entry external-vhost-user-fs external external vhost-user-fs "${logs[0]}" -

    leaf=$(producer_output_leaf "$run_dir" emmc-linux-pci) ||
        fail "expected one PCI eMMC producer run leaf"
    log=$run_dir/$leaf/positive-write/serial.log
    add_entry emmc-linux-pci emmc emmc pci "$log" -
    leaf=$(producer_output_leaf "$run_dir" emmc-linux-native) ||
        fail "expected one native eMMC producer run leaf"
    log=$run_dir/$leaf/positive-write/serial.log
    add_entry emmc-linux-native emmc emmc native "$log" -
    leaf=$(producer_output_leaf "$run_dir" bsp-autoboot) ||
        fail "expected one BSP autoboot producer run leaf"
    log=$run_dir/$leaf/positive/boot.log
    add_entry bsp-autoboot bsp autoboot initramfs "$log" -
    leaf=$(producer_output_leaf "$run_dir" bsp-disk-root) ||
        fail "expected one BSP disk-root producer run leaf"
    log=$run_dir/$leaf/positive/boot.log
    add_entry bsp-disk-root bsp disk-root ext4 "$log" -
    leaf=$(producer_output_leaf "$run_dir" emmc-uboot) ||
        fail "expected one U-Boot eMMC producer run leaf"
    log=$run_dir/$leaf/serial.log
    add_entry emmc-uboot emmc emmc uboot "$log" -

    mapfile -t logs < <(find "$run_dir/optional-categories/vsock" -mindepth 3 -maxdepth 3 \
        -path '*/positive/serial.log' -type f -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-vsock log, got ${#logs[@]}"
    add_entry external-vhost-user-vsock external external vhost-user-vsock "${logs[0]}" -

    mapfile -t logs < <(find "$run_dir/optional-categories/vhost-user-rng" -mindepth 3 -maxdepth 3 \
        -path '*/positive/serial.log' -type f -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-rng log, got ${#logs[@]}"
    add_entry external-vhost-user-rng external external vhost-user-rng "${logs[0]}" -

    mapfile -t logs < <(find "$run_dir/optional-categories/vhost-user-scsi" -mindepth 3 -maxdepth 3 \
        -path '*/positive/serial.log' -type f -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-scsi log, got ${#logs[@]}"
    add_entry external-vhost-user-scsi external external vhost-user-scsi "${logs[0]}" -

    mapfile -t logs < <(find "$run_dir/optional-categories/vhost-user-snd" -mindepth 3 -maxdepth 3 \
        -path '*/positive/serial.log' -type f -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-snd log, got ${#logs[@]}"
    add_entry external-vhost-user-snd external external vhost-user-snd "${logs[0]}" -

    mapfile -t logs < <(find "$run_dir/optional-categories/vhost-user-gpio" -mindepth 3 -maxdepth 3 \
        -path '*/positive/serial.log' -type f -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-gpio log, got ${#logs[@]}"
    add_entry external-vhost-user-gpio external external vhost-user-gpio "${logs[0]}" -

    mapfile -t logs < <(find "$run_dir/optional-categories/vhost-user-i2c" -mindepth 3 -maxdepth 3 \
        -path '*/positive/serial.log' -type f -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-i2c log, got ${#logs[@]}"
    add_entry external-vhost-user-i2c external external vhost-user-i2c "${logs[0]}" -

    mapfile -t logs < <(find "$run_dir/optional-categories/vhost-user-spi" -mindepth 3 -maxdepth 3 \
        -path '*/positive/serial.log' -type f -print 2>/dev/null | sort)
    ((${#logs[@]} == 1)) || fail "expected one vhost-user-spi log, got ${#logs[@]}"
    add_entry external-vhost-user-spi external external vhost-user-spi "${logs[0]}" -

    ((${#entry_id[@]} == 33)) ||
        fail "expected 33 canonical producers, got ${#entry_id[@]}"
}

write_new()
{
    local target=$1 mode=$2
    [[ ! -e $target && ! -L $target ]] || fail "refusing to replace existing F4 artifact: $target"
    local tmp
    tmp=$(mktemp "${target}.tmp.XXXXXX") || fail "cannot allocate temporary artifact: $target"
    chmod "$mode" "$tmp"
    if ! ln -T -- "$tmp" "$target"; then
        rm -f -- "$tmp"
        fail "artifact appeared during publication: $target"
    fi
    rm -f -- "$tmp"
}

producer_output_root()
{
    case $1 in
    emmc-linux-pci) printf '%s\n' emmc-linux ;;
    emmc-linux-native|emmc-uboot|bsp-autoboot|bsp-disk-root)
        printf '%s\n' "$1"
        ;;
    *) return 1 ;;
    esac
}

producer_output_leaf()
{
    local run_dir=$1 identity=$2 root pattern path leaf
    local -a matches
    root=$(producer_output_root "$identity") || return 1
    case $identity in
    emmc-linux-pci|emmc-linux-native)
        pattern='*/positive-write/serial.log'
        ;;
    emmc-uboot)
        pattern='serial.log'
        ;;
    bsp-autoboot|bsp-disk-root)
        pattern='*/positive/boot.log'
        ;;
    esac
    if [[ $identity == emmc-uboot ]]; then
        mapfile -t matches < <(find "$run_dir/$root" -mindepth 2 -maxdepth 2 \
            -type f -name "$pattern" -print 2>/dev/null | sort)
    else
        mapfile -t matches < <(find "$run_dir/$root" -type f -path "$pattern" \
            -print 2>/dev/null | sort)
    fi
    ((${#matches[@]} == 1)) || return 1
    path=${matches[0]}
    case $identity in
    emmc-linux-pci|emmc-linux-native) leaf=${path%/positive-write/serial.log} ;;
    emmc-uboot) leaf=${path%/serial.log} ;;
    bsp-autoboot|bsp-disk-root) leaf=${path%/positive/boot.log} ;;
    esac
    [[ $leaf == "$run_dir/$root/"* ]] || return 1
    printf '%s\n' "${leaf#"$run_dir"/}"
}

required_producer_outputs()
{
    local run_dir=$1 identity=$2 root leaf case_name file
    root=$(producer_output_root "$identity") || return 1
    leaf=$(producer_output_leaf "$run_dir" "$identity") || return 1
    case $identity in
    emmc-linux-pci|emmc-linux-native)
        for case_name in positive-write positive-remount negative-wrong-seed \
            negative-absent negative-wrong-type negative-corrupt-image \
            negative-missing-initrd; do
            for file in serial.log qmp.log qemu.log logs.sha256; do
                printf '%s/%s/%s\n' "$leaf" "$case_name" "$file"
            done
        done
        if [[ $identity == emmc-linux-native ]]; then
            for case_name in bootwp bootwp-remount; do
                for file in serial.log qmp.log qemu.log logs.sha256; do
                    printf '%s/%s/%s\n' "$leaf" "$case_name" "$file"
                done
            done
            printf '%s\n' "$leaf/native-verification.env"
        else
            printf '%s\n' "$leaf/host-verification.env"
        fi
        for case_name in negative-emmc-no-media negative-emmc-empty-backend \
            negative-emmc-undersized; do
            printf '%s/%s/qemu.log\n' "$leaf" "$case_name"
            printf '%s/%s/logs.sha256\n' "$leaf" "$case_name"
        done
        printf '%s\n' "$leaf/artifacts.sha256" \
            "$leaf/verification.sha256" "$leaf/final-images.sha256" \
            "$leaf/positive-write/serial.log.provenance"
        ;;
    emmc-uboot)
        for file in serial.log qmp.log qemu.log rpmb-trace.log \
            rpmb-trace.events logs.sha256 final-image.sha256 artifacts.sha256 \
            serial.log.provenance; do
            printf '%s/%s\n' "$leaf" "$file"
        done
        ;;
    bsp-autoboot)
        for case_name in positive missing-kernel missing-config \
            corrupt-kernel; do
            printf '%s/%s/boot.log\n' "$leaf" "$case_name"
            printf '%s/%s/command.txt\n' "$leaf" "$case_name"
            printf '%s/%s/logs.sha256\n' "$leaf" "$case_name"
        done
        printf '%s\n' "$leaf/positive/virtio-rx.log" \
            "$leaf/positive/boot.log.provenance" "$leaf/artifacts.sha256" \
            "$leaf/result.txt"
        ;;
    bsp-disk-root)
        printf '%s\n' "$leaf/positive/boot.log" "$leaf/positive/qmp.log" \
            "$leaf/positive/command.txt" "$leaf/positive/logs.sha256" \
            "$leaf/positive/virtio-rx.log" "$leaf/positive/persistence.sha256" \
            "$leaf/positive/persisted-data" "$leaf/positive/final-root.ext4" \
            "$leaf/positive/boot.log.provenance" "$leaf/missing-root/boot.log" \
            "$leaf/missing-root/qmp.log" "$leaf/missing-root/logs.sha256" \
            "$leaf/artifacts.sha256" "$leaf/result.txt"
        ;;
    esac
}

producer_output_tree_safe()
{
    local root=$1
    [[ -d $root && ! -L $root ]] || return 1
    if find "$root" -mindepth 1 -type l -print -quit | grep -q .; then
        return 1
    fi
    if find "$root" -mindepth 1 ! -type d ! -type f -print -quit | \
        grep -q .; then
        return 1
    fi
    return 0
}

write_producer_output_manifest()
{
    local run_dir=$1 target=$1/producer-outputs.tsv identity root rel path
    local -a files required
    write_new "$target" 600
    {
        printf '# cangyao-producer-outputs-v1\n'
        printf 'columns\tidentity\toutput_relpath\toutput_sha256\n'
        for identity in emmc-linux-pci emmc-linux-native emmc-uboot \
            bsp-autoboot bsp-disk-root; do
            root=$(producer_output_root "$identity")
            producer_output_tree_safe "$run_dir/$root" ||
                fail "producer output tree is missing or contains "\
                    "non-regular paths: $identity"
            mapfile -t required < <(
                required_producer_outputs "$run_dir" "$identity"
            )
            for rel in "${required[@]}"; do
                [[ -f $run_dir/$rel && ! -L $run_dir/$rel ]] ||
                    fail "required producer output is missing or "\
                        "symlinked: $rel"
            done
            mapfile -d '' -t files < <(
                find "$run_dir/$root" -type f -print0 | sort -z
            )
            ((${#files[@]} > 0)) ||
                fail "producer output tree is empty: $identity"
            for path in "${files[@]}"; do
                rel=${path#"$run_dir"/}
                safe_relative "$rel" || fail "unsafe producer output path: $rel"
                printf 'output\t%s\t%s\t%s\n' \
                    "$identity" "$rel" "$(sha256 "$path")"
            done
        done
    } >"$target"
    chmod 400 -- "$target"
}

verify_producer_output_manifest()
{
    local run_dir=$1 manifest=$1/producer-outputs.tsv
    local header tag identity rel digest extra
    local root path count expected_count id required_path
    local -a files required
    declare -A seen_path seen_identity count_by_identity
    require_mode_400 "$manifest" || return 1
    header=$(sed -n '1p' "$manifest")
    [[ $header == '# cangyao-producer-outputs-v1' ]] || return 1
    header=$(sed -n '2p' "$manifest")
    [[ $header == $'columns\tidentity\toutput_relpath\toutput_sha256' ]] ||
        return 1
    while IFS=$'\t' read -r tag identity rel digest extra ||
        [[ -n ${tag:-} ]]; do
        [[ $tag == output && -z ${extra:-} &&
           $digest =~ ^[0-9a-f]{64}$ ]] || return 1
        root=$(producer_output_root "$identity") || return 1
        [[ $rel == "$root/"* ]] || return 1
        safe_relative "$rel" && under_run "$run_dir" "$rel" || return 1
        path=$run_dir/$rel
        [[ -f $path && ! -L $path ]] || return 1
        [[ $(sha256 "$path") == "$digest" ]] || return 1
        [[ -z ${seen_path[$rel]+x} ]] || return 1
        seen_path[$rel]=1
        seen_identity[$identity]=1
        count=${count_by_identity[$identity]:-0}
        count_by_identity[$identity]=$((count + 1))
    done < <(tail -n +3 "$manifest")

    for id in emmc-linux-pci emmc-linux-native emmc-uboot \
        bsp-autoboot bsp-disk-root; do
        [[ -n ${seen_identity[$id]+x} ]] || return 1
        root=$(producer_output_root "$id") || return 1
        producer_output_tree_safe "$run_dir/$root" || return 1
        mapfile -d '' -t files < <(
            find "$run_dir/$root" -type f -print0 | sort -z
        )
        count=0
        for path in "${files[@]}"; do
            rel=${path#"$run_dir"/}
            [[ -n ${seen_path[$rel]+x} ]] || return 1
            count=$((count + 1))
        done
        expected_count=${count_by_identity[$id]:-0}
        [[ $count == "$expected_count" ]] || return 1
        mapfile -t required < <(required_producer_outputs "$run_dir" "$id")
        for required_path in "${required[@]}"; do
            [[ -n ${seen_path[$required_path]+x} ]] || return 1
        done
    done
}

immutable_manifest()
{
    local run_dir=$1 qemu=$2 target=$1/immutable-manifest.tsv
    local control=$run_dir/control-manifest.tsv artifacts=$run_dir/artifacts.sha256
    local run_manifest=$run_dir/run-manifest.tsv finalizer_sha
    regular_file "$control" || fail "missing control manifest"
    regular_file "$artifacts" || fail "missing artifact manifest"
    regular_file "$run_manifest" || fail "missing run manifest"
    regular_file "$run_dir/producer-outputs.tsv" ||
        fail "missing producer output manifest"
    finalizer_sha=$(sha256 "$script_dir/check-cangyao-f4-scope.sh")
    write_new "$target" 600
    {
        printf '# cangyao-f4-immutable-manifest-v1\n'
        printf 'run_dir\t%s\n' "$run_dir"
        printf 'qemu_path\t%s\n' "$qemu"
        printf 'qemu_sha256\t%s\n' "$(sha256 "$qemu")"
        printf 'control_manifest\t%s\n' "$(sha256 "$control")"
        printf 'artifact_manifest\t%s\n' "$(sha256 "$artifacts")"
        printf 'run_manifest\t%s\n' "$(sha256 "$run_manifest")"
        printf 'producer_outputs_manifest\t%s\n' \
            "$(sha256 "$run_dir/producer-outputs.tsv")"
        printf 'finalizer_sha256\t%s\n' "$finalizer_sha"
        while IFS= read -r line; do
            printf 'control_record\t%s\n' "$line"
        done <"$control"
    } >"$target"
    chmod 400 -- "$target"
}

write_final_sidecars()
{
    local run_dir=$1 qemu=$2 immutable_sha=$3 sidecar_dir=$1/final-sidecars
    local i target log provenance resource resource_sha resource_sidecar
    mkdir -p -- "$sidecar_dir"
    chmod 700 -- "$sidecar_dir"
    for i in "${!entry_id[@]}"; do
        log=${entry_log[$i]}; provenance=$log.provenance
        resource=${entry_resource[$i]}; resource_sha=-; resource_sidecar=-
        if [[ $resource != - ]]; then
            regular_file "$resource" || fail "missing resource record: $resource"
            regular_file "$resource.provenance" || fail "missing resource sidecar: $resource.provenance"
            resource_sha=$(sha256 "$resource")
            resource_sidecar=$(sha256 "$resource.provenance")
        fi
        require_log_binding "$run_dir" "$qemu" "$log" "$provenance" ||
            fail "invalid producer binding: $log"
        target="$sidecar_dir/${entry_id[$i]}.provenance"
        write_new "$target" 600
        {
            printf '# cangyao-f4-final-sidecar-v1\n'
            printf 'identity\t%s\n' "${entry_id[$i]}"
            printf 'role\t%s\n' "${entry_role[$i]}"
            printf 'profile\t%s\n' "${entry_profile[$i]}"
            printf 'variant\t%s\n' "${entry_variant[$i]}"
            printf 'log_relpath\t%s\n' "${log#"$run_dir"/}"
            printf 'log_sha256\t%s\n' "$(sha256 "$log")"
            printf 'log_provenance_sha256\t%s\n' "$(sha256 "$provenance")"
            printf 'resource_relpath\t%s\n' "${resource#"$run_dir"/}"
            printf 'resource_sha256\t%s\n' "$resource_sha"
            printf 'resource_sidecar_sha256\t%s\n' "$resource_sidecar"
            printf 'immutable_manifest_sha256\t%s\n' "$immutable_sha"
            printf 'qemu_sha256\t%s\n' "$(sha256 "$qemu")"
        } >"$target"
        chmod 400 -- "$target"
    done
}

write_final_manifest()
{
    local run_dir=$1 qemu=$2 immutable_sha=$3 target=$1/final-manifest.tsv
    local i sidecar sidecar_sha log resource resource_sha resource_sidecar_sha
    write_new "$target" 600
    {
        printf '# cangyao-f4-final-manifest-v1\n'
        printf 'run_identity\t%s\n' "$(basename "$run_dir")"
        printf 'immutable_manifest_sha256\t%s\n' "$immutable_sha"
        printf 'columns\tidentity\trole\tprofile\tvariant\tlog_relpath\tlog_sha256\tlog_provenance_sha256\tresource_relpath\tresource_sha256\tresource_sidecar_sha256\tfinal_sidecar_relpath\tfinal_sidecar_sha256\n'
        for i in "${!entry_id[@]}"; do
            sidecar="final-sidecars/${entry_id[$i]}.provenance"
            sidecar_sha=$(sha256 "$run_dir/$sidecar")
            log=${entry_log[$i]}; resource=${entry_resource[$i]}; resource_sha=-; resource_sidecar_sha=-
            if [[ $resource != - ]]; then
                resource_sha=$(sha256 "$resource")
                resource_sidecar_sha=$(sha256 "$resource.provenance")
            fi
            printf 'producer\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
                "${entry_id[$i]}" "${entry_role[$i]}" "${entry_profile[$i]}" \
                "${entry_variant[$i]}" "${log#"$run_dir"/}" "$(sha256 "$log")" \
                "$(sha256 "$log.provenance")" "${resource#"$run_dir"/}" \
                "$resource_sha" "$resource_sidecar_sha" "$sidecar" "$sidecar_sha"
        done
    } >"$target"
    chmod 400 -- "$target"
    local checksum=$target.sha256
    write_new "$checksum" 600
    (cd "$run_dir" && sha256sum "$(basename "$target")") >"$checksum"
    chmod 400 -- "$checksum"
}

verify_contract()
{
    local run_dir=$1 qemu=$2 immutable=$1/immutable-manifest.tsv
    local manifest=$1/final-manifest.tsv checksum=$1/final-manifest.tsv.sha256
    local immutable_sha expected qemu_sha line_count i producer_outputs
    local identity role profile variant log_rel log_sha log_prov_sha resource_rel resource_sha resource_sidecar_sha sidecar_rel sidecar_sha
    local log provenance resource sidecar
    declare -A seen

    [[ $run_dir == /* && -d $run_dir && ! -L $run_dir ]] || fail "invalid run directory"
    [[ -f $qemu && ! -L $qemu && -x $qemu ]] || fail "invalid QEMU binary"
    require_mode_400 "$immutable" || fail "invalid immutable manifest"
    require_mode_400 "$manifest" || fail "invalid final manifest"
    require_mode_400 "$checksum" || fail "invalid final manifest checksum"
    expected=$(awk '{print $1}' "$checksum")
    [[ $expected == "$(sha256 "$manifest")" ]] || fail "final manifest checksum mismatch"
    qemu_sha=$(sha256 "$qemu")
    [[ $(field qemu_sha256 "$immutable") == "$qemu_sha" ]] || fail "immutable QEMU hash mismatch"
    run_metadata_valid "$run_dir" "$immutable" "$manifest" ||
        fail "run directory identity mismatch"
    [[ $(field control_manifest "$immutable") == "$(sha256 "$run_dir/control-manifest.tsv")" ]] || fail "immutable control hash mismatch"
    [[ $(field artifact_manifest "$immutable") == "$(sha256 "$run_dir/artifacts.sha256")" ]] || fail "immutable artifact hash mismatch"
    [[ $(field run_manifest "$immutable") == "$(sha256 "$run_dir/run-manifest.tsv")" ]] || fail "immutable run hash mismatch"
    producer_outputs=$run_dir/producer-outputs.tsv
    [[ $(field producer_outputs_manifest "$immutable") == \
       "$(sha256 "$producer_outputs")" ]] ||
        fail "immutable producer output hash mismatch"
    verify_producer_output_manifest "$run_dir" ||
        fail "producer output closure drift"
    immutable_sha=$(sha256 "$immutable")
    [[ $(field immutable_manifest_sha256 "$manifest") == "$immutable_sha" ]] || fail "final manifest immutable hash mismatch"
    [[ $(head -n1 "$manifest") == '# cangyao-f4-final-manifest-v1' ]] || fail "invalid final manifest header"

    line_count=$(awk -F '\t' '$1 == "producer" { count++ } END { print count + 0 }' "$manifest")
    [[ $line_count == 33 ]] ||
        fail "expected 33 final producers, got $line_count"
    while IFS=$'\t' read -r tag identity role profile variant log_rel log_sha log_prov_sha resource_rel resource_sha resource_sidecar_sha sidecar_rel sidecar_sha; do
        [[ $tag == producer ]] || continue
        [[ -z ${seen[$identity]+x} ]] || fail "duplicate final producer: $identity"
        seen[$identity]=1
        producer_identity_valid "$identity" "$role" "$profile" "$variant" ||
            fail "producer identity contract mismatch: $identity"
        if ! safe_relative "$log_rel" || ! safe_relative "$sidecar_rel"; then
            fail "unsafe final path"
        fi
        log=$run_dir/$log_rel; provenance=$log.provenance; sidecar=$run_dir/$sidecar_rel
        [[ $log_sha == "$(sha256 "$log")" && $log_prov_sha == "$(sha256 "$provenance")" ]] || fail "log hash drift: $identity"
        require_log_binding "$run_dir" "$qemu" "$log" "$provenance" || fail "producer binding drift: $identity"
        producer_identity_binding_valid "$identity" "$provenance" ||
            fail "producer identity binding mismatch: $identity"
        require_mode_400 "$sidecar" || fail "invalid final sidecar: $identity"
        [[ $(field identity "$sidecar") == "$identity" &&
           $(field immutable_manifest_sha256 "$sidecar") == "$immutable_sha" &&
           $(field log_sha256 "$sidecar") == "$log_sha" &&
           $(field log_provenance_sha256 "$sidecar") == "$log_prov_sha" &&
           $(field qemu_sha256 "$sidecar") == "$qemu_sha" ]] || fail "final sidecar mismatch: $identity"
        [[ $sidecar_sha == "$(sha256 "$sidecar")" ]] || fail "final sidecar hash drift: $identity"
        if [[ $resource_rel == - ]]; then
            [[ $resource_sha == - && $resource_sidecar_sha == - ]] || fail "unexpected resource hash: $identity"
        else
            safe_relative "$resource_rel" || fail "unsafe resource path: $identity"
            resource=$run_dir/$resource_rel
            if ! regular_file "$resource" || ! regular_file "$resource.provenance"; then
                fail "missing resource: $identity"
            fi
            resource_contract_valid "$resource" "$identity" || fail "invalid resource lifecycle contract: $identity"
            [[ $resource_sha == "$(sha256 "$resource")" &&
               $resource_sidecar_sha == "$(sha256 "$resource.provenance")" ]] || fail "resource hash drift: $identity"
        fi
    done <"$manifest"
    for i in p3 baseline-normal baseline-nomsi p4-dtb-compat \
        emmc-linux-pci emmc-linux-native emmc-uboot bsp-autoboot \
        bsp-disk-root; do
        [[ -n ${seen[$i]+x} ]] || fail "missing canonical producer: $i"
    done
    [[ -d $run_dir/final-sidecars && ! -L $run_dir/final-sidecars ]] ||
        fail "missing final sidecar directory"
    printf '%s%s\n' \
        'F4 scope-fidelity contract verified: 33/33 producers and all ' \
        'eMMC/BSP producer outputs, QEMU-only.'
}

finalize()
{
    local run_dir=$1 qemu=$2 immutable_sha
    [[ $run_dir == /* ]] || fail "run directory must be absolute"
    run_dir=$(readlink -f -- "$run_dir") || fail "cannot canonicalize run directory"
    qemu=$(readlink -f -- "$qemu") || fail "cannot canonicalize QEMU"
    collect_entries "$run_dir"
    write_producer_output_manifest "$run_dir"
    immutable_manifest "$run_dir" "$qemu"
    immutable_sha=$(sha256 "$run_dir/immutable-manifest.tsv")
    write_final_sidecars "$run_dir" "$qemu" "$immutable_sha"
    write_final_manifest "$run_dir" "$qemu" "$immutable_sha"
    verify_contract "$run_dir" "$qemu"
}

self_test()
{
    local tmp file digest fixture leaf record journal manifest checksum sidecar
    local output_fixture output_tamper output_missing identity rel
    local output_root anchor
    local identity_log
    tmp=$(mktemp -d /tmp/cangyao-f4-scope-selftest.XXXXXX)
    self_test_tmp=$tmp
    trap 'rm -rf -- "$self_test_tmp"' EXIT
    file=$tmp/input
    printf 'stable\n' >"$file"
    digest=$(sha256 "$file")
    [[ $digest == "$(sha256 "$file")" ]] || return 1
    printf 'changed\n' >"$file"
    [[ $digest != "$(sha256 "$file")" ]] || return 1
    safe_relative ok/file
    if safe_relative ../escape || safe_relative /absolute || safe_relative a/b/c/../escape; then
        return 1
    fi

    fixture=$tmp/resource
    leaf=$fixture/20260927T000000Z-1.fixture
    mkdir -p "$leaf"
    record=$leaf/resource-final-record.tsv
    sidecar=$record.provenance
    journal=$leaf/profile-media-lifecycle.tsv
    manifest=$leaf/resource-manifest.tsv
    checksum=$manifest.sha256
    printf 'fixture\n' >"$leaf/fixture.bin"
    printf '%s\n' \
        '# cangyao-f4-resource-journal-v1' \
        'event	run_id	timestamp	pid	profile	variant	run_dir_fd	run_dir_dev	run_dir_inode	run_dir_type	run_dir_mode	journal_fd	journal_flags	journal_dev	journal_inode	journal_type	journal_mode	media_dir_fd	media_dir_flags	media_path	media_dev	media_inode	media_type	media_mode	helper_pid	children	outcome	listener_fd	listener_flags	listener_socket	listener_dev	listener_inode	listener_type	listener_mode' \
        'journal_created	20260927T000000Z-1	2026-09-27T00:00:00Z	1	fixture	variant	10	1	2	directory	700	11	0102001	1	3	regular file	600	-	-	-	-	-	-	-	-	-	open	-	-	-	-	-	-	-' \
        'final	20260927T000000Z-1	2026-09-27T00:00:01Z	1	fixture	variant	10	1	2	directory	700	11	0102001	1	3	regular file	600	-	-	-	-	-	-	-	-	-	original_status=0;cleanup_status=0	-	-	-	-	-	-	-' \
        >"$journal"
    printf '%s\n' \
        '# cangyao-f4-resource-final-v1' \
        'run_id	20260927T000000Z-1' \
        'run_identity	fixture' \
        'original_status	0' \
        'cleanup_status	0' \
        "journal_path	$journal" \
        "journal_sha256	$(sha256 "$journal")" \
        'boot_log_sha256	-' \
        'boot_log_provenance_sha256	-' \
        'run_dir_fd	10' \
        'journal_fd	11' \
        'journal_flags	0102001' \
        "spiflash_media_dir	-" \
        'spiflash_media_cleanup	not-created' \
        'extended_media_dir	-' \
        'extended_media_cleanup	not-created' \
        'qom_monitor_dir	-' \
        'qom_monitor_cleanup	not-created' \
        'extended_stream_dir	-' \
        'extended_stream_cleanup	not-created' \
        "run_media_dir	$fixture/cyp4-m.fixture" \
        'run_media_dir_fd	12' \
        'run_media_dir_flags	0100000' \
        'run_media_cleanup	removed' \
        'helper_pid	-' \
        'listener_fd	-' \
        'listener_flags	-' \
        'listener_socket	-' \
        'listener_dev	-' \
        'listener_inode	-' \
        'listener_type	-' \
        'listener_mode	-' \
        >"$record"
    printf '%s\n' \
        '# cangyao-f4-resource-sidecar-v1' \
        'run_identity	fixture' \
        "record_sha256	$(sha256 "$record")" \
        "journal_sha256	$(sha256 "$journal")" \
        'boot_log_sha256	-' \
        'boot_log_provenance_sha256	-' \
        'original_status	0' \
        'cleanup_status	0' \
        >"$sidecar"
    printf '%s\n' \
        '# cangyao-f4-resource-manifest-v1' \
        'artifact	sha256' \
        "fixture.bin	$(sha256 "$leaf/fixture.bin")" \
        "resource-final-record.tsv	$(sha256 "$record")" \
        "resource-final-record.tsv.provenance	$(sha256 "$sidecar")" \
        "profile-media-lifecycle.tsv	$(sha256 "$journal")" \
        >"$manifest"
    (cd "$leaf" && sha256sum resource-manifest.tsv) >"$checksum"
    chmod 400 "$record" "$sidecar" "$manifest" "$checksum"
    if ! resource_contract_valid "$record" fixture; then
        return 1
    fi

    cp -a "$fixture" "$tmp/path-tamper"
    chmod 600 "$tmp/path-tamper/20260927T000000Z-1.fixture/resource-final-record.tsv"
    sed -i "s#journal_path.*#journal_path\t/tmp/f4-self-test-journal#" \
        "$tmp/path-tamper/20260927T000000Z-1.fixture/resource-final-record.tsv"
    if resource_contract_valid \
        "$tmp/path-tamper/20260927T000000Z-1.fixture/resource-final-record.tsv" fixture; then
        return 1
    fi

    cp -a "$fixture" "$tmp/post-final"
    printf '%s\n' 'post-finalization-append' \
        >>"$tmp/post-final/20260927T000000Z-1.fixture/profile-media-lifecycle.tsv"
    if resource_contract_valid \
        "$tmp/post-final/20260927T000000Z-1.fixture/resource-final-record.tsv" fixture; then
        return 1
    fi

    cp -a "$fixture" "$tmp/bad-manifest"
    chmod 600 "$tmp/bad-manifest/20260927T000000Z-1.fixture/resource-manifest.tsv"
    sed -i 's/^fixture.bin\t[0-9a-f]*/fixture.bin\t00/' \
        "$tmp/bad-manifest/20260927T000000Z-1.fixture/resource-manifest.tsv"
    if resource_contract_valid \
        "$tmp/bad-manifest/20260927T000000Z-1.fixture/resource-final-record.tsv" fixture; then
        return 1
    fi

    cp -a "$fixture" "$tmp/outside-9p"
    if awk -F '\t' -v OFS='\t' -v outside="$tmp/outside-9p" '
        ($1 == "journal_created" || $1 == "final") {
            $18 = 12; $19 = "0100000"; $20 = outside "/profile-media.9p"
            $21 = 1; $22 = 2; $23 = "directory"; $24 = 700
            $26 = outside "/profile-media.9p/host-payload"
        }
        { print }
    ' "$tmp/outside-9p/20260927T000000Z-1.fixture/profile-media-lifecycle.tsv" \
        >"$tmp/outside-9p/journal.tmp"; then
        mv -- "$tmp/outside-9p/journal.tmp" \
            "$tmp/outside-9p/20260927T000000Z-1.fixture/profile-media-lifecycle.tsv"
    else
        return 1
    fi
    if resource_contract_valid \
        "$tmp/outside-9p/20260927T000000Z-1.fixture/resource-final-record.tsv" fixture; then
        return 1
    fi

    cp -a "$fixture" "$tmp/socket-path"
    awk -F '\t' -v OFS='\t' '
        ($1 == "journal_created" || $1 == "final") {
            $28 = 12; $29 = "0200000"; $30 = "/tmp/forged-vhost.sock"
            $31 = 1; $32 = 2; $33 = "socket"; $34 = 600
        }
        { print }
    ' "$tmp/socket-path/20260927T000000Z-1.fixture/profile-media-lifecycle.tsv" \
        >"$tmp/socket-path/journal.tmp"
    mv -- "$tmp/socket-path/journal.tmp" \
        "$tmp/socket-path/20260927T000000Z-1.fixture/profile-media-lifecycle.tsv"
    if resource_contract_valid \
        "$tmp/socket-path/20260927T000000Z-1.fixture/resource-final-record.tsv" fixture; then
        return 1
    fi

    cp -a "$fixture" "$tmp/forged-cleanup"
    sed -i 's/^cleanup_status\t0$/cleanup_status\t1/' \
        "$tmp/forged-cleanup/20260927T000000Z-1.fixture/resource-final-record.tsv"
    if resource_contract_valid \
        "$tmp/forged-cleanup/20260927T000000Z-1.fixture/resource-final-record.tsv" fixture; then
        return 1
    fi

    entry_id=(fixture)
    if (add_entry fixture p4 fixture variant "$record" "$record"); then
        return 1
    fi
    entry_id=()
    if producer_identity_valid p4-dtb-compat compatibility compatibility dtb; then
        return 1
    fi
    producer_identity_valid p4-dtb-compat p4-dtb-compat compatibility dtb || return 1
    printf 'CANGYAO-GUEST-PROBE\n' >"$tmp/stale.log"
    test_qemu=$(readlink -f -- "$qemu_root/build/qemu-system-riscv64")
    [[ -x $test_qemu ]] || return 1
    "$script_dir/cangyao-evidence-provenance.sh" \
        "$tmp/stale.log" "$test_qemu" check-cangyao-p4.sh >/dev/null
    printf 'stale\n' >>"$tmp/stale.log"
    if require_log_binding "$tmp" "$test_qemu" "$tmp/stale.log" \
        "$tmp/stale.log.provenance"; then
        return 1
    fi
    identity_log=$tmp/producer-identity.log
    printf 'identity fixture\n' >"$identity_log"
    CANGYAO_EVIDENCE_IDENTITY=emmc-linux-native \
        "$script_dir/cangyao-evidence-provenance.sh" \
        "$identity_log" "$test_qemu" check-cangyao-emmc-linux.sh >/dev/null
    producer_identity_binding_valid emmc-linux-native \
        "$identity_log.provenance" || return 1
    if producer_identity_binding_valid emmc-linux-pci \
        "$identity_log.provenance"; then
        return 1
    fi
    printf 'run_dir\t%s\n' "$tmp/original" >"$tmp/immutable"
    printf 'run_identity\tforeign\n' >"$tmp/manifest"
    run_metadata_valid "$tmp/foreign" "$tmp/immutable" "$tmp/manifest" &&
        return 1

    output_fixture=$tmp/producer-output-fixture
    mkdir -p "$output_fixture"
    for identity in emmc-linux-pci emmc-linux-native emmc-uboot \
        bsp-autoboot bsp-disk-root; do
        output_root=$(producer_output_root "$identity")
        case $identity in
        emmc-linux-pci|emmc-linux-native)
            anchor=$output_root/selftest/positive-write/serial.log
            ;;
        emmc-uboot)
            anchor=$output_root/selftest/serial.log
            ;;
        bsp-autoboot|bsp-disk-root)
            anchor=$output_root/selftest/positive/boot.log
            ;;
        esac
        mkdir -p "$output_fixture/$(dirname -- "$anchor")"
        printf 'fixture output: %s\n' "$anchor" >"$output_fixture/$anchor"
        while IFS= read -r rel; do
            mkdir -p "$output_fixture/$(dirname -- "$rel")"
            printf 'fixture output: %s\n' "$rel" >"$output_fixture/$rel"
        done < <(required_producer_outputs "$output_fixture" "$identity")
    done
    write_producer_output_manifest "$output_fixture"
    verify_producer_output_manifest "$output_fixture" || return 1

    output_tamper=$tmp/producer-output-tamper
    cp -a "$output_fixture" "$output_tamper"
    printf '%s\n' 'post-seal tamper' \
        >>"$output_tamper/emmc-linux-native/selftest/native-verification.env"
    if verify_producer_output_manifest "$output_tamper"; then
        return 1
    fi

    output_missing=$tmp/producer-output-missing
    cp -a "$output_fixture" "$output_missing"
    rm -- "$output_missing/bsp-disk-root/selftest/positive/qmp.log"
    if verify_producer_output_manifest "$output_missing"; then
        return 1
    fi

    printf '%s%s\n' \
        'F4 scope self-test passed path, lifecycle, identity, digest, and ' \
        'producer-output tamper controls.'
}

case ${1:-} in
--finalize)
    (($# == 3)) || { usage; exit 2; }
    finalize "$2" "$3"
    ;;
--verify)
    (($# == 3)) || { usage; exit 2; }
    run_dir=$(readlink -f -- "$2") || fail "cannot canonicalize run directory"
    qemu=$(readlink -f -- "$3") || fail "cannot canonicalize QEMU"
    collect_entries "$run_dir"
    verify_contract "$run_dir" "$qemu"
    ;;
--self-test)
    (($# == 1)) || { usage; exit 2; }
    self_test
    ;;
*)
    usage
    exit 2
    ;;
esac
