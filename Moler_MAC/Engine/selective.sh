#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Selective Clean entry point for the pinned Mole engine.
set -eo pipefail
umask 077
export LC_ALL=C
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ "$EUID" != 0 ]] || exit 1

bin="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# Use upstream protection, whitelist, identity, logging and deletion dispatch.
source "$bin/../lib/core/common.sh"
export MOLE_CURRENT_COMMAND=clean
export MOLE_DELETE_MODE=trash
unset MOLE_DRY_RUN MOLE_TEST_MODE MOLE_TEST_NO_AUTH MOLE_TEST_TRASH_DIR

home="$(get_invoking_home)"
[[ -n "$home" ]] || exit 1
trash_tool="$bin/MolerTrash"
[[ -x "$trash_tool" ]] || exit 1

cd /
load_mole_whitelist "$home" >&2 || exit 1
canonical_home="$(cd -P -- "$home" && pwd -P)"
logs="$canonical_home/Library/Logs"

matches_root() {
    local root="$1"
    local path="$root"
    while [[ "$path" != "$canonical_home" ]]; do
        [[ "$path" == "$canonical_home/"* && -d "$path" && ! -L "$path" ]] || return 1
        path="${path%/*}"
    done
}

parent_identity() {
    matches_root "$1" || return 1
    /usr/bin/stat -f '%d:%i:%u' "$1"
}

candidate_identity() {
    local path="$1"
    [[ -f "$path" && ! -L "$path" && "$path" != *[[:cntrl:]]* ]] || return 1
    local identity
    identity="$(/usr/bin/stat -f '%d:%i:%u:%l:%z:%.9Fm:%.9Fc' "$path")" || return 1
    local dev inode uid links size mt ct
    IFS=: read -r dev inode uid links size mt ct <<< "$identity"
    [[ "$uid" == "$EUID" && "$links" == 1 && "$size" =~ ^[0-9]+$ ]] || return 1
    [[ "${mt%%.*}" =~ ^[0-9]+$ && "${mt%%.*}" -le "$cutoff" ]] || return 1
    printf '%s\n' "$identity"
}

unprotected() {
    ! is_path_whitelisted "$1" &&
        ! is_path_whitelisted "$home/${1#"$canonical_home"/}" &&
        validate_path_for_deletion "$1" >&2
}

app_log_idle() {
    local records status=0
    records="$(run_with_timeout 3 /usr/sbin/lsof -nP -a -u "$EUID" -F p -- "$1" 2>&1)" || status=$?
    [[ "$status" == 1 && -z "$records" ]]
}

# Override only this command's Trash transport. mole_delete keeps its identity
# rechecks and audit; the macOS adapter never falls back to a permanent delete.
_mole_move_to_trash() {
    local path="$1" needs_sudo="$2" expected_parent="$3" expected_parent_id="$4"
    local expected_target_id="$5"
    [[ "$needs_sudo" == false && "$path" == "$moving_path" ]] || return 1
    _mole_trash_target_still_safe "$path" "$expected_parent" "$expected_parent_id" "$expected_target_id" || return $?
    load_mole_whitelist "$home" >&2 && unprotected "$path" || return 1
    if [[ "$moving_category" == appLog ]] && ! app_log_idle "$path"; then
        return 1
    fi
    [[ "$(parent_identity "${path%/*}")" == "$moving_parent" &&
       "$(candidate_identity "$path")" == "$moving_identity" ]] || return 1
    "$trash_tool" "$path" "$moving_identity" "$moving_parent" >&2 || return $?
    transported=1
}

cutoff=$(( $(/bin/date +%s) - 7 * 86400 ))
shopt -s nullglob
paths=()
parents=()
identities=()
categories=()
count=0
partial=0
scan_root() {
    local category="$1" root="$2" parent path identity
    [[ -e "$root" || -L "$root" ]] || return 0
    if ! parent="$(parent_identity "$root")" || [[ ! -r "$root" || ! -x "$root" ]]; then
        partial=1
        return 0
    fi
    for path in "$root"/*; do
        case "$category:$path" in
            diagnostic:*.ips|diagnostic:*.crash|diagnostic:*.diag|diagnostic:*.hang|diagnostic:*.spin) ;;
            rotatedLog:*.log.gz|rotatedLog:*.log.[0-9]|rotatedLog:*.log.[0-9].gz) ;;
            appLog:*.log|appLog:*.log.gz|appLog:*.log.[0-9]|appLog:*.log.[0-9].gz) ;;
            *) continue ;;
        esac
        identity="$(candidate_identity "$path" 2>/dev/null)" || continue
        unprotected "$path" || continue
        if [[ "$count" == 250 ]]; then partial=1; return 0; fi
        paths[count]="$path"
        parents[count]="$parent"
        identities[count]="$identity"
        categories[count]="$category"
        count=$((count + 1))
    done
}
scan_root diagnostic "$logs/DiagnosticReports"
scan_root diagnostic "$logs/DiagnosticReports/Retired"
scan_root rotatedLog "$logs"
shopt -s nocasematch
for root in "$logs"/*; do
    [[ -d "$root" && ! -L "$root" ]] || continue
    case "$root" in
        "$logs/DiagnosticReports"|"$logs/mole"|"$logs/Moler"|"$logs/com.openai.codex"|"$logs/Codex") continue ;;
    esac
    scan_root appLog "$root"
    if [[ "$count" == 250 ]]; then partial=1; break; fi
done
shopt -u nocasematch

# Snapshot lives in this process. JSON contains display paths and numeric IDs;
# the apply channel cannot submit a path or create a new candidate.
{
    for ((i=0; i<count; i++)); do
        IFS=: read -r dev inode uid links size rest <<< "${identities[i]}"
        printf '%s\0%s\0%s\0%s\0' "$i" "${paths[i]}" "$size" "${categories[i]}"
    done
} | /usr/bin/perl -MJSON::PP -MEncode -e '
    local $/ = "\0";
    my @items;
    while (defined(my $id = <STDIN>)) {
        my ($path, $size, $category) = map { scalar <STDIN> } 1..3;
        chomp($id, $path, $size, $category);
        push @items, {id => 0+$id, path => Encode::decode("UTF-8", $path, Encode::FB_CROAK), size => 0+$size, category => $category};
    }
    print JSON::PP->new->utf8->encode({kind=>"preview", items=>\@items, partial=>($ARGV[0] ? JSON::PP::true : JSON::PP::false)}), "\n";
' "$partial"

request=''
IFS= read -r -t 600 request || exit 0
[[ "$request" =~ ^apply(\ (0|[1-9][0-9]{0,2}))+$ && "${#request}" -lt 1100 ]] || exit 2
IFS=' ' read -r -a fields <<< "$request"
chosen=()
# Preflight the complete selection before performing any operation.
for index in "${fields[@]:1}"; do
    [[ "$index" -lt "$count" && "${chosen[index]:-0}" == 0 ]] || exit 2
    chosen[index]=1
done

# flock locks the shared open file description inherited from this shell.
# It releases on process exit even if the app is interrupted.
lock_root="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"
lock_file="${lock_root%/}/com.thunstorm.moler.apply.lock"
[[ -n "$lock_root" && -d "$lock_root" && -O "$lock_root" && ! -L "$lock_file" ]] || exit 3
[[ ! -e "$lock_file" || ( -f "$lock_file" && -O "$lock_file" ) ]] || exit 3
exec 9>>"$lock_file"
if ! /usr/bin/perl -MFcntl=:flock -e 'open(my $lock,"<&=9") or exit 1; exit(flock($lock, LOCK_EX|LOCK_NB) ? 0 : 1)'; then
    for index in "${fields[@]:1}"; do
        printf '{"kind":"result","id":%s,"status":"busy"}\n' "$index"
    done
    printf '%s\n' '{"kind":"finished"}'
    exit 0
fi

cancelled=0
trap 'cancelled=1' TERM INT
for index in "${fields[@]:1}"; do
    moving_path="${paths[index]}"
    moving_parent="${parents[index]}"
    moving_identity="${identities[index]}"
    moving_category="${categories[index]}"
    transported=0
    result=kept
    if [[ "$cancelled" == 1 ]]; then
        result=cancelled
    elif [[ "$(parent_identity "${moving_path%/*}" 2>/dev/null)" == "$moving_parent" &&
            "$(candidate_identity "$moving_path" 2>/dev/null)" == "$moving_identity" ]] &&
         load_mole_whitelist "$home" >&2 && unprotected "$moving_path" &&
         identity="$(mole_deletion_identity "$moving_path")"; then
        if [[ "$moving_category" == appLog ]] && ! app_log_idle "$moving_path"; then
            result=kept
        elif mole_delete "$moving_path" false "$identity" >&2; then
            if [[ "$transported" == 1 ]]; then result=trashed; fi
        else
            result=failed
        fi
    fi
    printf '{"kind":"result","id":%s,"status":"%s"}\n' "$index" "$result"
done
printf '%s\n' '{"kind":"finished"}'
