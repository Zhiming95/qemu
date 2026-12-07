#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Shared rules for source snapshot creation and archive acceptance.

cangyao_bsp_private_source_path()
{
    local path=$1 component
    [[ ${path##*/} != .debug-journal.md ]] || return 0
    local -a components=()
    IFS=/ read -r -a components <<<"$path"
    for component in "${components[@]}"; do
        case $component in
            .git|.omo|.tmp|.cache|.codebuddy|.codex|.claude|.agents|\
            agent-logs|node_modules)
                return 0 ;;
        esac
    done
    case "/$path/" in */agents/logs/*) return 0 ;; esac
    return 1
}

cangyao_bsp_generated_source_path()
{
    local path=$1 component
    # Only the repositories' root build/output trees are generated. A nested
    # source directory named build/ or output/ is ordinary source material.
    case ${path#./} in build|build/*|output|output/*) return 0 ;; esac
    return 1
}

cangyao_bsp_source_path_excluded()
{
    local path=$1 tracked=${2:-no}
    cangyao_bsp_private_source_path "$path" && return 0
    if [[ $tracked != yes ]] && cangyao_bsp_generated_source_path "$path"; then
        return 0
    fi
    return 1
}

cangyao_bsp_archive_has_only_allowed_paths()
{
    local archive=$1 tracked_paths=$2 scratch=$3 member
    local members="$scratch/archive-members.txt"
    tar -tJf "$archive" >"$members" || return 1
    while IFS= read -r member || [[ -n $member ]]; do
        member=${member#./}
        member=${member%/}
        [[ -n $member ]] || return 1
        cangyao_bsp_private_source_path "$member" && return 1
        if cangyao_bsp_generated_source_path "$member" &&
           ! LC_ALL=C grep -Fqx -- "$member" "$tracked_paths"; then
            return 1
        fi
    done <"$members"
    return 0
}
