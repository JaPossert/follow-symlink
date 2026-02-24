#!/usr/bin/env bash
# follow-symlink.sh
# Watches configured directories for folder/file moves and updates any symlinks
# pointing to the moved paths — keeping them valid automatically.
#
# Requires: inotify-tools  →  sudo dnf install inotify-tools
#
# Usage:
#   follow-symlink [--dry-run]

set -euo pipefail

DRY_RUN=false
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=true

# ── Config discovery (XDG-aware, no hardcoded paths) ─────────────────────────
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
CONFIG_FILE="${XDG_CONFIG_HOME}/follow-symlink/follow-symlink.conf"
# ─────────────────────────────────────────────────────────────────────────────

# ── Defaults (overridden by config file) ─────────────────────────────────────
WATCH_DIRS=("$HOME/Documents/SingularStructure")
SYMLINK_SEARCH_ROOT="$HOME"
WRAPPER_DIRS=("$HOME/.local/bin")   # scanned for wrapper scripts to patch
LOG_FILE="${XDG_CONFIG_HOME}/follow-symlink/follow-symlink.log"
MAX_LOG_LINES=2000
# ─────────────────────────────────────────────────────────────────────────────

[[ -f "$CONFIG_FILE" ]] && source "$CONFIG_FILE"

mkdir -p "$(dirname "$LOG_FILE")"

log() {
    local level="$1"; shift
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] [$level] $*"
    echo "$msg" | tee -a "$LOG_FILE"

    local lines
    lines=$(wc -l < "$LOG_FILE")
    if (( lines > MAX_LOG_LINES )); then
        tail -n "$MAX_LOG_LINES" "$LOG_FILE" > "${LOG_FILE}.tmp" \
            && mv "${LOG_FILE}.tmp" "$LOG_FILE"
    fi
}

update_symlinks() {
    local old_path="$1"
    local new_path="$2"

    log INFO "Move detected: '$old_path' → '$new_path'"

    local found=0

    while IFS= read -r -d '' link; do
        local target
        target="$(readlink "$link")"

        # Resolve relative targets against the link's own directory
        if [[ "$target" != /* ]]; then
            target="$(cd "$(dirname "$link")" && realpath -m "$target" 2>/dev/null || echo "$target")"
        fi

        if [[ "$target" == "$old_path" ]]; then
            (( ++found ))
            if $DRY_RUN; then
                log DRY "Would update: $link → $new_path"
            else
                ln -sfn "$new_path" "$link"
                log  OK  "Updated: $link → $new_path"
            fi

        elif [[ "$target" == "$old_path/"* ]]; then
            (( ++found ))
            local suffix="${target#"$old_path"}"
            local updated="${new_path}${suffix}"
            if $DRY_RUN; then
                log DRY "Would update: $link → $updated"
            else
                ln -sfn "$updated" "$link"
                log  OK  "Updated: $link → $updated"
            fi
        fi

    done < <(find "$SYMLINK_SEARCH_ROOT" -maxdepth 10 -type l -print0 2>/dev/null)

    if (( found == 0 )); then
        log INFO "No symlinks pointed to '$old_path' — nothing to update"
    fi
}

update_wrappers() {
    local old_path="$1"
    local new_path="$2"
    local found=0

    for dir in "${WRAPPER_DIRS[@]}"; do
        [[ -d "$dir" ]] || continue

        while IFS= read -r -d '' file; do
            # Skip symlinks — handled by update_symlinks
            [[ -L "$file" ]] && continue
            # Skip non-text / non-readable files
            [[ -r "$file" ]] || continue

            if grep -qF "$old_path" "$file" 2>/dev/null; then
                (( ++found ))
                if $DRY_RUN; then
                    log DRY "Would patch wrapper: $file"
                else
                    # Replace all occurrences of old_path with new_path in the file
                    sed -i "s|${old_path}|${new_path}|g" "$file"
                    log  OK  "Patched wrapper: $file"
                fi
            fi
        done < <(find "$dir" -maxdepth 1 -type f -print0 2>/dev/null)
    done

    if (( found == 0 )); then
        log INFO "No wrapper scripts referenced '$old_path' — nothing to patch"
    fi
}

on_move() {
    local old_path="$1"
    local new_path="$2"
    update_symlinks "$old_path" "$new_path"
    update_wrappers "$old_path" "$new_path"
}

# ── Preflight ─────────────────────────────────────────────────────────────────
if ! command -v inotifywait &>/dev/null; then
    echo "ERROR: inotifywait not found. Install with:"
    echo "  sudo dnf install inotify-tools"
    exit 1
fi

existing_dirs=()
for d in "${WATCH_DIRS[@]}"; do
    if [[ -d "$d" ]]; then
        existing_dirs+=("$d")
    else
        log WARN "Watch directory does not exist (skipping): $d"
    fi
done

if (( ${#existing_dirs[@]} == 0 )); then
    log ERROR "No valid watch directories found — exiting"
    exit 1
fi
# ─────────────────────────────────────────────────────────────────────────────

log INFO "follow-symlink daemon starting"
$DRY_RUN && log INFO "DRY-RUN mode — no symlinks will be modified"
log INFO "Watching:  ${existing_dirs[*]}"
log INFO "Searching: $SYMLINK_SEARCH_ROOT (symlinks), ${WRAPPER_DIRS[*]} (wrappers)"

declare -A pending_moves

while IFS=' ' read -r event cookie path; do
    case "$event" in
        MOVED_FROM|MOVED_FROM,ISDIR)
            pending_moves["$cookie"]="$path"
            ;;
        MOVED_TO|MOVED_TO,ISDIR)
            if [[ -n "${pending_moves[$cookie]+x}" ]]; then
                on_move "${pending_moves[$cookie]}" "$path"
                unset "pending_moves[$cookie]"
            else
                log WARN "MOVED_TO without matching MOVED_FROM (cookie=$cookie, path=$path)"
            fi
            ;;
    esac
done < <(
    inotifywait \
        --monitor \
        --recursive \
        --format '%e %c %w%f' \
        --event MOVED_FROM \
        --event MOVED_TO \
        "${existing_dirs[@]}" 2>/dev/null
)
