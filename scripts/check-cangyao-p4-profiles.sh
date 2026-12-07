#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
matrix=${CANGYAO_P4_PROFILE_MATRIX:-"$script_dir/cangyao-p4-profiles.tsv"}
guest_claims=$script_dir/cangyao-guest-datapath.tsv

fail()
{
    printf 'Cangyao P4 profile check failed: %s\n' "$*" >&2
    exit 1
}

usage()
{
    printf 'usage: %s --contract [MATRIX] | --list-runs [MATRIX] | --run-all QEMU OUTPUT_DIR | --verify-logs OUTPUT_DIR [QEMU] | --qtree-versions QEMU | --self-test\n' "${0##*/}"
}

require_matrix()
{
    [[ -f $matrix && ! -L $matrix ]] ||
        fail "profile matrix is missing or not a regular file: $matrix"
    [[ -f $guest_claims && ! -L $guest_claims ]] ||
        fail "baseline guest-claim ledger is missing: $guest_claims"
}

check_contract()
{
    require_matrix
    local baseline_claim_count profile_guest_count expected_profile_claims actual_profile_claims

    baseline_claim_count=$(awk -F '\t' '
        $1 ~ /^#/ || NF == 0 { next }
        ++rows == 1 { next }
        NF == 4 && $2 ~ /^(p4|p4-io|emmc-linux)$/ { count++ }
        END { print count + 0 }
    ' "$guest_claims")
    [[ $baseline_claim_count -eq 27 ]] ||
        fail "expected 27 baseline claims, got $baseline_claim_count"
    profile_guest_count=$(awk -F '\t' '
        $1 !~ /^#/ && NF == 4 && $2 ~ /^p4-profile:/ { count++ }
        END { print count + 0 }
    ' "$guest_claims")
    [[ $profile_guest_count -eq 17 ]] ||
        fail "expected 17 profile guest claims, got $profile_guest_count"
    expected_profile_claims=$(awk -F '\t' '
        $1 !~ /^#/ && NF == 5 {
            printf "%s\tp4-profile:%s\t%s\t%s\n", $2, $3, $5, $1
        }
    ' "$matrix" | sort)
    actual_profile_claims=$(awk -F '\t' '
        $1 !~ /^#/ && NF == 4 && $2 ~ /^p4-profile:/ { print }
    ' "$guest_claims" | sort)
    [[ $actual_profile_claims == "$expected_profile_claims" ]] ||
        fail 'profile guest claims do not exactly match the profile ownership ledger'

    awk -F '\t' -v baseline_claims="$baseline_claim_count" '
    function reject(message) {
        printf("Cangyao P4 profile contract rejected: %s\n", message) > "/dev/stderr"
        bad = 1
    }
    function csv_has(csv, wanted, count, item, fields) {
        count = split(csv, fields, ",")
        for (item = 1; item <= count; item++) {
            if (fields[item] == wanted) return 1
        }
        return 0
    }
    function graph_has(graph, wanted, count, item, fields, pair) {
        count = split(graph, fields, ",")
        for (item = 1; item <= count; item++) {
            split(fields[item], pair, ":")
            if (pair[1] == wanted && pair[2] ~ /^(cli|embedded|child)$/) return 1
        }
        return 0
    }
    $1 ~ /^#/ || NF == 0 { next }
    NF == 8 {
        run_count++
        run_id = $1
        if (run_id in run_seen) reject("duplicate run identity: " run_id)
        run_seen[run_id] = 1
        run_profile[run_id] = $2
        run_variant[run_id] = $3
        run_targets[run_id] = $4
        run_owner[run_id] = $5
        run_mode[run_id] = $6
        run_evidence[run_id] = $7
        run_graph[run_id] = $8
        profile_count[$2]++

        if ($2 == "baseline") {
            if (!(($3 == "normal" && $6 == "normal" && $7 == "baseline_claims") ||
                  ($3 == "nomsi" && $6 == "nomsi" && $7 == "diagnostic_only")))
                reject("invalid baseline run: " run_id)
        } else if ($2 == "storage") {
            if ($3 !~ /^(scsi-pci|core|uas)$/) reject("invalid storage variant: " $3)
        } else if ($2 == "network") {
            if ($3 !~ /^(e1000|igb|vmxnet3)$/) reject("invalid network variant: " $3)
        } else if ($2 == "input") {
            if ($3 !~ /^(pci-keyboard|pci-mouse|usb-keyboard|usb-mouse)$/)
                reject("invalid input variant: " $3)
        } else if ($2 == "external") {
            if ($3 !~ /^(vhost-user-blk|9p)$/) reject("invalid external variant: " $3)
        } else {
            reject("invalid profile: " $2)
        }
        if ($6 !~ /^(normal|nomsi)$/) reject("invalid interrupt mode: " $6)
        if ($7 == "diagnostic_only" && $4 != "-")
            reject("diagnostic run owns targets: " run_id)
        if ($4 != "-") {
            target_count = split($4, target_fields, ",")
            for (target_index = 1; target_index <= target_count; target_index++) {
                target = target_fields[target_index]
                if (!graph_has($8, target))
                    reject("run target is absent from object graph: " run_id "/" target)
            }
        }
        next
    }
    NF == 5 {
        claim_count++
        claim_token[claim_count] = $1
        claim_model[claim_count] = $2
        claim_run[claim_count] = $3
        claim_owner[claim_count] = $4
        claim_kind[claim_count] = $5
        if ($1 !~ /^CANGYAO_[A-Z0-9_]+=[^[:space:]]+$/)
            reject("invalid evidence token: " $1)
        if ($1 in token_seen) reject("duplicate claim token: " $1)
        token_seen[$1] = 1
        if ($2 in model_seen) reject("duplicate claimed model: " $2)
        model_seen[$2] = 1
        next
    }
    { reject("unexpected field count " NF " on row: " $1) }
    END {
        if (run_count != 18) reject("expected 18 runs, got " run_count)
        if (profile_count["baseline"] != 2 || profile_count["storage"] != 4 ||
            profile_count["network"] != 6 || profile_count["input"] != 4 ||
            profile_count["external"] != 2)
            reject("run distribution must be baseline/storage/network/input/external=2/4/6/4/2")
        if (!("baseline-normal" in run_seen) || !("baseline-nomsi" in run_seen))
            reject("baseline normal/nomsi runs are missing")
        if (claim_count != 17) reject("expected 17 profile model claims, got " claim_count)
        for (claim = 1; claim <= claim_count; claim++) {
            run_id = claim_run[claim]
            model = claim_model[claim]
            if (!(run_id in run_seen)) {
                reject("claim names nonexistent run: " claim_token[claim] "/" run_id)
                continue
            }
            if (claim_owner[claim] != run_owner[run_id])
                reject("claim owner does not match run: " claim_token[claim])
            if (!csv_has(run_targets[run_id], model))
                reject("claim model does not match run target: " claim_token[claim] "/" model)
            if (!graph_has(run_graph[run_id], model))
                reject("claim model is absent from run object graph: " claim_token[claim] "/" model)
            if (run_mode[run_id] != "normal" || run_evidence[run_id] == "diagnostic_only")
                reject("claim is owned by a non-redeeming run: " claim_token[claim])
            if (claim_kind[claim] !~ /^(payload_checksum|payload_bytes|irq_delta|register_payload)$/)
                reject("invalid proof kind: " claim_kind[claim])
        }
        if (baseline_claims + claim_count != 44)
            reject("expected 44 total baseline+profile claims")
        if (bad) exit 1
        printf("P4 profile contract passed: runs=%d targets=%d claims=%d (baseline=%d profile=%d, QEMU-only).\n",
               run_count, claim_count, baseline_claims + claim_count,
               baseline_claims, claim_count)
    }
    ' "$matrix" || exit 1
}

list_runs()
{
    check_contract >/dev/null
    awk -F '\t' '$1 !~ /^#/ && NF == 8 { print }' "$matrix"
}

profile_log_binding_valid()
{
    local log=$1 provenance=$2 expected_qemu=${3:-}
    local declared_log_sha declared_qemu_sha declared_qemu_path
    local declared_producer_sha declared_producer_path
    local actual_log_sha actual_qemu_sha

    declared_log_sha=$(awk -F '\t' '$1 == "log_sha256" { print $2 }' "$provenance")
    declared_qemu_sha=$(awk -F '\t' '$1 == "qemu_sha256" { print $2 }' "$provenance")
    declared_qemu_path=$(awk -F '\t' '$1 == "qemu_path" { print $2 }' "$provenance")
    declared_producer_sha=$(awk -F '\t' '$1 == "producer_sha256" { print $2 }' "$provenance")
    declared_producer_path=$(awk -F '\t' '$1 == "producer_path" { print $2 }' "$provenance")
    [[ $declared_log_sha =~ ^[0-9a-f]{64}$ &&
       $declared_qemu_sha =~ ^[0-9a-f]{64}$ &&
       -n $declared_qemu_path && -f $declared_qemu_path &&
       ! -L $declared_qemu_path && -x $declared_qemu_path ]] || return 1
    actual_log_sha=$(sha256sum "$log" | cut -d' ' -f1)
    actual_qemu_sha=$(sha256sum "$declared_qemu_path" | cut -d' ' -f1)
    [[ $actual_log_sha == "$declared_log_sha" ]] || return 1
    [[ $actual_qemu_sha == "$declared_qemu_sha" ]] || return 1
    if [[ -n $declared_producer_sha || -n $declared_producer_path ]]; then
        [[ $declared_producer_sha =~ ^[0-9a-f]{64}$ &&
           -n $declared_producer_path && -f $declared_producer_path &&
           ! -L $declared_producer_path ]] || return 1
        [[ $(sha256sum "$declared_producer_path" | cut -d' ' -f1) == "$declared_producer_sha" ]] || return 1
    fi
    if [[ -n $expected_qemu ]]; then
        [[ -f $expected_qemu && ! -L $expected_qemu && -x $expected_qemu ]] ||
            return 1
        [[ $(readlink -f "$declared_qemu_path") == $(readlink -f "$expected_qemu") ]] ||
            return 1
        actual_qemu_sha=$(sha256sum "$expected_qemu" | cut -d' ' -f1)
        [[ $actual_qemu_sha == "$declared_qemu_sha" ]] || return 1
    fi
}

resource_journal_path_contract_valid()
{
    local run_dir=$1 journal=$2

    awk -F '\t' -v run_dir="$run_dir" '
        NR <= 2 { next }
        {
            seen++
            if ($4 !~ /^[0-9]+$/) {
                bad=1
            }
            if ($20 == "" || $20 == "-") {
                if ($18 != "-" || $19 != "-") {
                    bad=1
                }
            } else {
                media_prefix=run_dir "/profile-media."
                media_suffix=substr($20, length(media_prefix) + 1)
                if (index($20, media_prefix) != 1 || media_suffix == "" ||
                    media_suffix ~ /\// || ($18 != "-" && $18 !~ /^[0-9]+$/) ||
                    $19 !~ /^[0-7]+$/) {
                    bad=1
                }
                if (media_fd == "") {
                    media_fd=$18
                }
            }
            if ($26 != "" && $26 != "-") {
                child_count=split($26, children, ",")
                for (i=1; i <= child_count; i++) {
                    separator=index(children[i], "\\|")
                    child=separator ? substr(children[i], 1, separator - 1) : children[i]
                    if (index(child, $20 "/") != 1) {
                        bad=1
                    }
                }
            }
            if ($30 == "") {
                if ($28 != "" || $29 != "" || $31 != "" || $32 != "" ||
                    $33 != "" || $34 != "") {
                    bad=1
                }
            } else {
                expected_listener="/proc/" $4 "/fd/" media_fd "/vhost.sock"
                if ($28 !~ /^[0-9]+$/ || $29 !~ /^[0-7]+$/ ||
                    $30 != expected_listener || $33 != "socket" ||
                    $31 !~ /^[0-9]+$/ || $32 !~ /^[0-9]+$/ ||
                    $34 !~ /^[0-7]+$/) {
                    bad=1
                }
            }
        }
        END {
            exit (seen && !bad) ? 0 : 1
        }
    ' "$journal"
}

resource_final_contract_valid()
{
    local run_id=$1 run_dir=$2 record sidecar manifest manifest_checksum journal
    local record_sha journal_sha boot_sha boot_provenance_sha artifact expected actual
    local journal_relpath run_dir_fd journal_fd journal_flags
    local run_media_dir run_media_basename run_media_dir_fd run_media_dir_flags run_media_cleanup
    local spiflash_media_dir spiflash_media_basename spiflash_media_cleanup
    local extended_media_dir extended_media_basename extended_media_cleanup
    local qom_monitor_dir qom_monitor_basename qom_monitor_cleanup
    local extended_stream_dir extended_stream_basename extended_stream_cleanup
    local final_count final_line cleanup_post_count cleanup_post_status

    record=$run_dir/resource-final-record.tsv
    sidecar=$run_dir/resource-final-record.tsv.provenance
    manifest=$run_dir/resource-manifest.tsv
    manifest_checksum=$run_dir/resource-manifest.tsv.sha256
    journal=$run_dir/profile-media-lifecycle.tsv
    for artifact in "$record" "$sidecar" "$manifest" "$manifest_checksum" "$journal"; do
        [[ -f $artifact && ! -L $artifact && -s $artifact ]] || return 1
    done
    [[ $(stat -c '%a' "$record") == 400 &&
       $(stat -c '%a' "$sidecar") == 400 &&
       $(stat -c '%a' "$manifest") == 400 &&
       $(stat -c '%a' "$manifest_checksum") == 400 ]] || return 1
    [[ $(head -n1 "$record") == '# cangyao-f4-resource-final-v1' ]] || return 1
    [[ $(head -n1 "$sidecar") == '# cangyao-f4-resource-sidecar-v1' ]] || return 1
    [[ $(head -n1 "$manifest") == '# cangyao-f4-resource-manifest-v1' ]] || return 1
    [[ $(awk -F '\t' '$1 == "run_identity" { print $2 }' "$record") == "$run_id" ]] || return 1
    [[ $(awk -F '\t' '$1 == "run_identity" { print $2 }' "$sidecar") == "$run_id" ]] || return 1
    [[ $(awk -F '\t' '$1 == "original_status" { print $2 }' "$record") == 0 &&
       $(awk -F '\t' '$1 == "cleanup_status" { print $2 }' "$record") == 0 ]] || return 1
    [[ $(awk -F '\t' '$1 == "journal_path" { print $2 }' "$record") == "$journal" ]] || return 1
    journal_relpath=${journal#"$run_dir"/}
    [[ $run_dir == /* && $journal == "$run_dir/"* &&
       $journal_relpath == profile-media-lifecycle.tsv &&
       $(readlink -f -- "$journal") == "$run_dir/$journal_relpath" ]] || return 1
    run_dir_fd=$(awk -F '\t' '$1 == "run_dir_fd" { print $2 }' "$record")
    journal_fd=$(awk -F '\t' '$1 == "journal_fd" { print $2 }' "$record")
    journal_flags=$(awk -F '\t' '$1 == "journal_flags" { print $2 }' "$record")
    [[ $run_dir_fd =~ ^[0-9]+$ && $journal_fd =~ ^[0-9]+$ &&
       $journal_flags =~ ^[0-7]+$ && $journal_fd != "$run_dir_fd" ]] || return 1
    (( (8#$journal_flags & 8#2000) == 8#2000 )) || return 1
    run_media_dir=$(awk -F '\t' '$1 == "run_media_dir" { print $2 }' "$record")
    run_media_cleanup=$(awk -F '\t' '$1 == "run_media_cleanup" { print $2 }' "$record")
    run_media_basename=${run_media_dir##*/}
    run_media_dir_fd=$(awk -F '\t' '$1 == "run_media_dir_fd" { print $2 }' "$record")
    run_media_dir_flags=$(awk -F '\t' '$1 == "run_media_dir_flags" { print $2 }' "$record")
    [[ $run_media_dir == /* && $run_media_basename == cyp4-m.* &&
       $run_media_dir_fd =~ ^[0-9]+$ && $run_media_dir_flags =~ ^[0-7]+$ &&
       $run_media_cleanup == removed &&
       ! -e $run_media_dir && ! -L $run_media_dir ]] || return 1
    spiflash_media_dir=$(awk -F '\t' '$1 == "spiflash_media_dir" { print $2 }' "$record")
    spiflash_media_cleanup=$(awk -F '\t' '$1 == "spiflash_media_cleanup" { print $2 }' "$record")
    if [[ $spiflash_media_dir == "-" ]]; then
        [[ $spiflash_media_cleanup == not-created ]] || return 1
    else
        spiflash_media_basename=${spiflash_media_dir##*/}
        [[ $spiflash_media_dir == /* && $spiflash_media_basename == cangyao-spiflash.* &&
           $spiflash_media_cleanup == removed &&
           ! -e $spiflash_media_dir && ! -L $spiflash_media_dir ]] || return 1
    fi
    extended_media_dir=$(awk -F '\t' '$1 == "extended_media_dir" { print $2 }' "$record")
    extended_media_cleanup=$(awk -F '\t' '$1 == "extended_media_cleanup" { print $2 }' "$record")
    qom_monitor_dir=$(awk -F '\t' '$1 == "qom_monitor_dir" { print $2 }' "$record")
    qom_monitor_cleanup=$(awk -F '\t' '$1 == "qom_monitor_cleanup" { print $2 }' "$record")
    extended_stream_dir=$(awk -F '\t' '$1 == "extended_stream_dir" { print $2 }' "$record")
    extended_stream_cleanup=$(awk -F '\t' '$1 == "extended_stream_cleanup" { print $2 }' "$record")
    if [[ -n $extended_media_dir || -n $qom_monitor_dir || -n $extended_stream_dir ]]; then
        if [[ $extended_media_dir == "-" ]]; then
            [[ $extended_media_cleanup == not-created ]] || return 1
        else
            extended_media_basename=${extended_media_dir##*/}
            [[ $extended_media_dir == /* &&
               $extended_media_basename == cangyao-p4-io-media.* &&
               $extended_media_cleanup == removed &&
               ! -e $extended_media_dir && ! -L $extended_media_dir ]] || return 1
        fi
        if [[ $qom_monitor_dir == "-" ]]; then
            [[ $qom_monitor_cleanup == not-created ]] || return 1
        else
            qom_monitor_basename=${qom_monitor_dir##*/}
            [[ $qom_monitor_dir == /* && $qom_monitor_basename == cyp4io-mon.* &&
               $qom_monitor_cleanup == removed &&
               ! -e $qom_monitor_dir && ! -L $qom_monitor_dir ]] || return 1
        fi
        if [[ $extended_stream_dir == "-" ]]; then
            [[ $extended_stream_cleanup == not-created ]] || return 1
        else
            extended_stream_basename=${extended_stream_dir##*/}
            [[ $extended_stream_dir == /* &&
               $extended_stream_basename == cangyao-p4-io-serial.* &&
               $extended_stream_cleanup == removed &&
               ! -e $extended_stream_dir && ! -L $extended_stream_dir ]] || return 1
        fi
    fi

    record_sha=$(sha256sum "$record" | cut -d' ' -f1)
    journal_sha=$(sha256sum "$journal" | cut -d' ' -f1)
    boot_sha=$(awk -F '\t' '$1 == "boot_log_sha256" { print $2 }' "$record")
    boot_provenance_sha=$(awk -F '\t' '$1 == "boot_log_provenance_sha256" { print $2 }' "$record")
    [[ $record_sha == "$(awk -F '\t' '$1 == "record_sha256" { print $2 }' "$sidecar")" ]] || return 1
    [[ $journal_sha == "$(awk -F '\t' '$1 == "journal_sha256" { print $2 }' "$sidecar")" ]] || return 1
    [[ $boot_sha =~ ^[0-9a-f]{64}$ && $boot_provenance_sha =~ ^[0-9a-f]{64}$ ]] || return 1
    [[ $(sha256sum "$manifest" | cut -d' ' -f1) == "$(awk '{ print $1 }' "$manifest_checksum")" ]] || return 1

    final_count=$(awk -F '\t' 'NR > 2 && $1 == "final" { count++; final = NR } END { print count "+" final "+" NR }' "$journal")
    IFS=+ read -r final_count final_line _ <<<"$final_count"
    [[ $final_count == 1 && $final_line == "$(wc -l <"$journal")" ]] || return 1
    cleanup_post_count=$(awk -F '\t' '$1 == "cleanup_post" { count++; status = $27 } END { print count "+" status }' "$journal")
    IFS=+ read -r cleanup_post_count cleanup_post_status <<<"$cleanup_post_count"
    [[ $cleanup_post_count == 1 && $cleanup_post_status == removed* ]] || return 1
    resource_journal_path_contract_valid "$run_dir" "$journal" || return 1

    while IFS=$'\t' read -r artifact expected; do
        [[ $artifact == artifact || -z $artifact ]] && continue
        [[ $artifact != /* && $artifact != *..* && $artifact != *'/'* ]] || return 1
        [[ -f $run_dir/$artifact && ! -L $run_dir/$artifact ]] || return 1
        actual=$(sha256sum "$run_dir/$artifact" | cut -d' ' -f1)
        [[ $actual == "$expected" ]] || return 1
    done < <(tail -n +3 "$manifest")
}

resource_aggregate_contract_valid()
{
    local output_dir=$1 expected_qemu=${2:-}
    local aggregate=$output_dir/resource-aggregate.tsv
    local aggregate_checksum=$aggregate.sha256
    local run_id leaf_path record_sha sidecar_sha manifest_sha journal_sha
    local record sidecar manifest journal boot_log provenance declared_qemu_sha actual
    local expected=0 observed=0
    local -a expected_runs
    declare -A seen_runs

    for artifact in "$aggregate" "$aggregate_checksum"; do
        [[ -f $artifact && ! -L $artifact && -s $artifact ]] || return 1
        [[ $(stat -c '%a' "$artifact") == 400 ]] || return 1
    done
    [[ $(head -n1 "$aggregate") == '# cangyao-f4-resource-aggregate-v1' ]] || return 1
    [[ $(sha256sum "$aggregate" | cut -d' ' -f1) == "$(awk '{ print $1 }' "$aggregate_checksum")" ]] || return 1
    [[ $(awk -F '\t' '$1 == "producer" { print $2 }' "$aggregate") == check-cangyao-p4-profiles.sh ]] || return 1
    [[ $(awk -F '\t' '$1 == "producer_sha256" { print $2 }' "$aggregate") == \
       "$(sha256sum "$script_dir/check-cangyao-p4-profiles.sh" | cut -d' ' -f1)" ]] || return 1
    [[ $(awk -F '\t' '$1 == "profile_count" { print $2 }' "$aggregate") == 16 ]] || return 1
    mapfile -t expected_runs < <(list_runs | awk -F '\t' '$2 != "baseline" { print $1 }')
    ((${#expected_runs[@]} == 16)) || return 1

    while IFS=$'\t' read -r run_id leaf_path record_sha sidecar_sha manifest_sha journal_sha; do
        [[ $run_id == run_id || -z $run_id ]] && continue
        ((expected++))
        [[ $run_id =~ ^[a-z0-9-]+$ && $leaf_path == "$run_id/"* &&
           $leaf_path != /* && $leaf_path != *..* && $leaf_path != *'/'*'/'* ]] || return 1
        [[ -z ${seen_runs[$run_id]+x} ]] || return 1
        seen_runs[$run_id]=1
        [[ $record_sha =~ ^[0-9a-f]{64}$ && $sidecar_sha =~ ^[0-9a-f]{64}$ &&
           $manifest_sha =~ ^[0-9a-f]{64}$ && $journal_sha =~ ^[0-9a-f]{64}$ ]] || return 1
        record=$output_dir/$leaf_path/resource-final-record.tsv
        sidecar=$output_dir/$leaf_path/resource-final-record.tsv.provenance
        manifest=$output_dir/$leaf_path/resource-manifest.tsv
        journal=$output_dir/$leaf_path/profile-media-lifecycle.tsv
        boot_log=$output_dir/$leaf_path/boot.log
        provenance=$boot_log.provenance
        [[ -d $output_dir/$run_id && ! -L $output_dir/$run_id &&
           -d $output_dir/$leaf_path && ! -L $output_dir/$leaf_path ]] || return 1
        resource_final_contract_valid "$run_id" "$output_dir/$leaf_path" || return 1
        [[ $(sha256sum "$record" | cut -d' ' -f1) == "$record_sha" &&
           $(sha256sum "$sidecar" | cut -d' ' -f1) == "$sidecar_sha" &&
           $(sha256sum "$manifest" | cut -d' ' -f1) == "$manifest_sha" &&
           $(sha256sum "$journal" | cut -d' ' -f1) == "$journal_sha" ]] || return 1
        declared_qemu_sha=$(awk -F '\t' '$1 == "qemu_sha256" { print $2 }' "$provenance")
        [[ $declared_qemu_sha =~ ^[0-9a-f]{64}$ ]] || return 1
        if [[ -n $expected_qemu ]]; then
            [[ $declared_qemu_sha == "$(sha256sum "$expected_qemu" | cut -d' ' -f1)" ]] || return 1
        fi
        if ((observed == 0)); then
            actual=$declared_qemu_sha
        else
            [[ $declared_qemu_sha == "$actual" ]] || return 1
        fi
        observed=$((observed + 1))
    done < <(awk -F '\t' 'NR >= 5 && NF == 6 { print }' "$aggregate")

    ((expected == 16 && observed == 16)) || return 1
    for run_id in "${expected_runs[@]}"; do
        [[ -n ${seen_runs[$run_id]+x} ]] || return 1
    done
}

write_resource_aggregate()
{
    local output_dir=$1 aggregate=$1/resource-aggregate.tsv checksum=$1/resource-aggregate.tsv.sha256
    local tmp checksum_tmp run_id record leaf_dir leaf_path sidecar manifest journal boot_log provenance
    local qemu_sha producer_sha

    [[ ! -e $aggregate && ! -L $aggregate && ! -e $checksum && ! -L $checksum ]] ||
        fail "resource aggregate already exists: $output_dir"
    tmp=$(mktemp "$output_dir/.resource-aggregate.XXXXXX")
    checksum_tmp=$(mktemp "$output_dir/.resource-aggregate-checksum.XXXXXX")
    {
        printf '%s\n' '# cangyao-f4-resource-aggregate-v1'
        printf 'producer\tcheck-cangyao-p4-profiles.sh\n'
        producer_sha=$(sha256sum "$script_dir/check-cangyao-p4-profiles.sh" | cut -d' ' -f1)
        printf 'producer_sha256\t%s\n' "$producer_sha"
        printf 'profile_count\t16\n'
        printf 'columns\trun_id\tleaf_path\trecord_sha256\tsidecar_sha256\tmanifest_sha256\tjournal_sha256\n'
        while IFS=$'\t' read -r run_id _ _ _ _ _ _ _; do
            [[ $run_id != baseline-* ]] || continue
            mapfile -t records < <(find "$output_dir/$run_id" -mindepth 2 -maxdepth 2 \
                -name resource-final-record.tsv -type f 2>/dev/null | sort)
            ((${#records[@]} == 1)) || fail "run $run_id must have one resource final record"
            record=${records[0]}
            leaf_dir=$(dirname "$record")
            leaf_path=${leaf_dir#"$output_dir/"}
            sidecar=$leaf_dir/resource-final-record.tsv.provenance
            manifest=$leaf_dir/resource-manifest.tsv
            journal=$leaf_dir/profile-media-lifecycle.tsv
            boot_log=$leaf_dir/boot.log
            provenance=$boot_log.provenance
            [[ -f $provenance && ! -L $provenance ]] || fail "run $run_id lacks boot provenance"
            qemu_sha=$(awk -F '\t' '$1 == "qemu_sha256" { print $2 }' "$provenance")
            [[ $qemu_sha =~ ^[0-9a-f]{64}$ ]] || fail "run $run_id has invalid QEMU hash"
            printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$run_id" "$leaf_path" \
                "$(sha256sum "$record" | cut -d' ' -f1)" \
                "$(sha256sum "$sidecar" | cut -d' ' -f1)" \
                "$(sha256sum "$manifest" | cut -d' ' -f1)" \
                "$(sha256sum "$journal" | cut -d' ' -f1)"
        done < <(list_runs)
    } >"$tmp"
    chmod 400 "$tmp"
    mv -- "$tmp" "$aggregate"
    (cd "$output_dir" && sha256sum "$(basename "$aggregate")" >"$checksum_tmp")
    chmod 400 "$checksum_tmp"
    mv -- "$checksum_tmp" "$checksum"
}

verify_logs()
{
    local output_dir=${1:-} expected_qemu=${2:-}
    local run_id profile variant mode evidence log provenance value
    local expected=0 observed=0
    local -a logs owned_tokens observed_tokens

    check_contract >/dev/null
    [[ -n $output_dir && -d $output_dir && ! -L $output_dir ]] ||
        fail "profile output directory is missing, symlinked, or not a directory: $output_dir"
    output_dir=$(cd "$output_dir" && pwd)
    if [[ -n $expected_qemu ]]; then
        expected_qemu=$(readlink -f "$expected_qemu") ||
            fail "profile QEMU path cannot be resolved: $expected_qemu"
    fi

    while IFS=$'\t' read -r run_id profile variant _ _ mode evidence _; do
        [[ $profile != baseline ]] || continue
        expected=$((expected + 1))
        mapfile -t logs < <(find "$output_dir/$run_id" -mindepth 2 -maxdepth 2 \
            -name boot.log -type f 2>/dev/null | sort)
        ((${#logs[@]} == 1)) ||
            fail "run $run_id must produce exactly one boot.log, got ${#logs[@]}"
        log=${logs[0]}
        provenance=$log.provenance
        [[ -f $provenance && ! -L $provenance ]] ||
            fail "run $run_id has no regular provenance sidecar"
        profile_log_binding_valid "$log" "$provenance" "$expected_qemu" ||
            fail "run $run_id has stale or invalid log/QEMU hash binding"
        value=$(awk -F '\t' '$1 == "producer" { print $2 }' "$provenance")
        [[ $value == check-cangyao-p4-profiles.sh ]] ||
            fail "run $run_id names untrusted producer: $value"
        value=$(awk -F '\t' '$1 == "run_identity" { print $2 }' "$provenance")
        [[ $value == "$run_id" ]] ||
            fail "run identity mismatch: expected $run_id, got $value"
        value=$(awk -F '\t' '$1 == "profile" { print $2 }' "$provenance")
        [[ $value == "$profile" ]] || fail "profile mismatch for $run_id"
        value=$(awk -F '\t' '$1 == "variant" { print $2 }' "$provenance")
        [[ $value == "$variant" ]] || fail "variant mismatch for $run_id"
        value=$(awk -F '\t' '$1 == "interrupt_mode" { print $2 }' "$provenance")
        [[ $value == "$mode" ]] || fail "interrupt mode mismatch for $run_id"
        grep -Eq '^CANGYAO_GUEST_PROBE_PROFILE_(STORAGE|NETWORK|INPUT|EXTERNAL)_OK[[:space:]]*$' "$log" ||
            fail "run $run_id lacks its profile pass sentinel"
        if grep -Eq '^CANGYAO_[A-Z0-9_]*FAIL(=[^[:space:]]*)?[[:space:]]*$' "$log"; then
            fail "run $run_id contains a guest failure sentinel"
        fi

        mapfile -t owned_tokens < <(awk -F '\t' -v run="$run_id" \
            '$1 !~ /^#/ && NF == 5 && $3 == run { print $1 }' "$matrix")
        mapfile -t observed_tokens < <(sed 's/\r$//' "$log" |
            awk '/^CANGYAO_P4_MODEL_[A-Z0-9_]+=1$/ { print }')
        if [[ $evidence == diagnostic_only ]]; then
            ((${#owned_tokens[@]} == 0 && ${#observed_tokens[@]} == 0)) ||
                fail "diagnostic run $run_id emitted redeemable model claims"
        else
            [[ $(printf '%s\n' "${owned_tokens[@]}" | sort) == \
               $(printf '%s\n' "${observed_tokens[@]}" | sort) ]] ||
                fail "run $run_id model claims do not match its ledger ownership"
        fi
        resource_final_contract_valid "$run_id" "$(dirname "$log")" ||
            fail "run $run_id has an invalid or mutable F4 resource final contract"
        observed=$((observed + 1))
    done < <(list_runs)

    [[ $expected -eq 16 && $observed -eq $expected ]] ||
        fail "expected 16 non-baseline profile logs, verified $observed"
    resource_aggregate_contract_valid "$output_dir" "$expected_qemu" ||
        fail 'profile resource aggregate contract is missing, mutable, or inconsistent'
    printf 'P4 profile logs verified: %d/16 run identities, QEMU-only.\n' "$observed"
}

run_all()
{
    local qemu_bin=${1:-} output_dir=${2:-}
    local run_id profile variant mode helper

    check_contract >/dev/null
    [[ -n $qemu_bin && -x $qemu_bin ]] ||
        fail "--run-all requires an executable QEMU binary"
    [[ -n $output_dir && ! -e $output_dir ]] ||
        fail "--run-all output directory must not already exist: $output_dir"
    mkdir -p "$output_dir"
    helper=${CANGYAO_VHOST_USER_BLK:-"$(dirname "$qemu_bin")/contrib/vhost-user-blk/vhost-user-blk"}
    [[ -x $helper ]] || fail "vhost-user-blk helper is not executable: $helper"

    while IFS=$'\t' read -r run_id profile variant _ _ mode _ _; do
        [[ $profile != baseline ]] || continue
        printf 'P4 profile run: %s (%s/%s/%s)\n' "$run_id" "$profile" "$variant" "$mode"
        if ! env CANGYAO_P4_PROFILE="$profile" CANGYAO_P4_VARIANT="$variant" \
            CANGYAO_P4_INTERRUPT_MODE="$mode" \
            CANGYAO_P4_EVIDENCE_DIR="$output_dir/$run_id" \
            CANGYAO_VHOST_USER_BLK="$helper" \
            "$script_dir/check-cangyao-p4.sh" "$qemu_bin"; then
            fail "profile execution failed: $run_id"
        fi
    done < <(list_runs)
    write_resource_aggregate "$output_dir"
    verify_logs "$output_dir" "$qemu_bin"
}

check_qtree_versions()
{
    local qemu_bin=${1:-}
    [[ -n $qemu_bin && -x $qemu_bin ]] ||
        fail "--qtree-versions requires an executable QEMU binary argument"
    "$qemu_bin" -machine help >/dev/null 2>&1 ||
        fail "executable does not provide QEMU machine help"
    grep -Eq '^cangyao-rv64([[:space:]]|$)' <("$qemu_bin" -machine help) ||
        fail "QEMU does not advertise cangyao-rv64"
    printf 'P4 profile QEMU identity accepted.\n'
}

self_test()
{
    local tmp matrix_backup status=0 test_log test_qemu test_provenance
    tmp=$(mktemp -d /tmp/cangyao-p4-profiles-selftest.XXXXXX)
    cleanup_self_test() { rm -rf "${tmp:-}"; }
    trap cleanup_self_test EXIT
    cp -- "$matrix" "$tmp/matrix"
    matrix_backup=$matrix

    assert_fails()
    {
        local description=$1
        if CANGYAO_P4_PROFILE_MATRIX="$matrix" \
           bash "$script_dir/check-cangyao-p4-profiles.sh" --contract >/dev/null 2>&1; then
            printf '%s self-test unexpectedly passed\n' "$description" >&2
            return 1
        fi
    }

    cp -- "$tmp/matrix" "$tmp/duplicate-run"
    awk -F '\t' '$1 == "storage-scsi-pci-normal" { print; exit }' "$tmp/matrix" >>"$tmp/duplicate-run"
    matrix=$tmp/duplicate-run
    assert_fails 'duplicate run' || return 1

    sed '/^CANGYAO_P4_MODEL_USB_UAS=1/d' "$tmp/matrix" >"$tmp/missing-claim"
    matrix=$tmp/missing-claim
    assert_fails 'missing claim' || return 1

    sed 's/\tstorage\/scsi-pci\tirq_delta$/\tnetwork\/e1000\tirq_delta/' "$tmp/matrix" >"$tmp/wrong-owner"
    matrix=$tmp/wrong-owner
    assert_fails 'wrong claim owner' || return 1

    sed 's/\tstorage-scsi-pci-normal\tstorage\/scsi-pci\tirq_delta$/\tnonexistent-run\tstorage\/scsi-pci\tirq_delta/' "$tmp/matrix" >"$tmp/detached-run"
    matrix=$tmp/detached-run
    assert_fails 'detached claim run' || return 1

    sed 's/\tvirtio-scsi-pci\tstorage-scsi-pci-normal/\tnonexistent-model\tstorage-scsi-pci-normal/' "$tmp/matrix" >"$tmp/detached-model"
    matrix=$tmp/detached-model
    assert_fails 'detached claim model' || return 1

    sed 's/\tnetwork\te1000\te1000\t/\tnetwork\tnetwork\te1000\t/' "$tmp/matrix" >"$tmp/invalid-network"
    matrix=$tmp/invalid-network
    assert_fails 'invalid network variant' || return 1

    cp -- "$tmp/matrix" "$tmp/extra-run"
    printf '%s\n' 'extra-run	baseline	normal	-	baseline/normal	normal	baseline_claims	-' >>"$tmp/extra-run"
    matrix=$tmp/extra-run
    assert_fails 'extra run' || return 1

    test_log=$tmp/boot.log
    test_qemu=$tmp/qemu
    test_provenance=$test_log.provenance
    printf 'CANGYAO_GUEST_PROBE_PASS\n' >"$test_log"
    cp -- /bin/true "$test_qemu"
    {
        printf 'qemu_path\t%s\n' "$test_qemu"
        printf 'qemu_sha256\t%s\n' "$(sha256sum "$test_qemu" | cut -d' ' -f1)"
        printf 'log_sha256\t%s\n' "$(sha256sum "$test_log" | cut -d' ' -f1)"
    } >"$test_provenance"
    profile_log_binding_valid "$test_log" "$test_provenance" "$test_qemu" ||
        return 1
    printf 'tampered\n' >>"$test_log"
    if profile_log_binding_valid "$test_log" "$test_provenance" "$test_qemu"; then
        printf 'tampered log self-test unexpectedly passed\n' >&2
        return 1
    fi
    sed -i '/tampered/d' "$test_log"
    printf 'tampered\n' >>"$test_qemu"
    if profile_log_binding_valid "$test_log" "$test_provenance" "$test_qemu"; then
        printf 'stale QEMU self-test unexpectedly passed\n' >&2
        return 1
    fi

    matrix=$matrix_backup
    check_contract >/dev/null
    printf 'P4 profile self-test passed all embedded negative controls.\n'
    return "$status"
}

case ${1:-} in
--contract)
    shift
    [[ $# -eq 0 ]] || matrix=$1
    check_contract
    ;;
--list-runs)
    shift
    [[ $# -eq 0 ]] || matrix=$1
    list_runs
    ;;
--run-all)
    shift
    (($# == 2)) || { usage >&2; exit 2; }
    run_all "$1" "$2"
    ;;
--verify-logs)
    shift
    (($# == 1 || $# == 2)) || { usage >&2; exit 2; }
    verify_logs "$1" "${2:-}"
    ;;
--qtree-versions)
    shift
    check_qtree_versions "${1:-}"
    ;;
--self-test)
    self_test
    ;;
*)
    usage >&2
    exit 2
    ;;
esac
