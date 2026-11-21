#!/bin/bash
# Expand the signed app's offline runtime into a private, content-addressed cache.
set -euo pipefail
umask 077
resource="$(cd "$(dirname "$0")" && pwd)"
read -r digest < "$resource/runtime.sha256"
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || { echo "包装组件校验清单损坏" >&2; exit 1; }
base="${SREC_PACK_CACHE:-$HOME/Library/Caches/local.srec.app/PackagingRuntime}"
root="$base/$digest"
if [[ ! -x "$root/bin/node" ]]; then
    mkdir -p "$base"
    staged="$(mktemp -d "$base/.runtime.XXXXXX")"
    trap 'rm -rf "$staged"' EXIT
    actual="$(/usr/bin/shasum -a 256 "$resource/runtime.tgz")"
    [[ "${actual%% *}" = "$digest" ]] || { echo "包装组件校验失败，请重新安装 SREC" >&2; exit 1; }
    /usr/bin/tar -xzf "$resource/runtime.tgz" -C "$staged"
    # ln -h never follows a competing process's winning directory link.
    if /bin/ln -sh "$staged" "$root" 2>/dev/null; then trap - EXIT; else [[ -x "$root/bin/node" ]]; fi
fi
export PATH="$root/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export HYPERFRAMES_FFMPEG_PATH="$root/bin/ffmpeg" HYPERFRAMES_FFPROBE_PATH="$root/bin/ffprobe"
export HYPERFRAMES_BROWSER_PATH="$root/chrome/chrome-headless-shell"
export HYPERFRAMES_NO_TELEMETRY=1 DO_NOT_TRACK=1 OPENMOTION_TELEMETRY=0 MOTION_BIND_HOST=127.0.0.1
unset NODE_OPTIONS NODE_PATH OPENMOTION_EDITOR_LOCK_FD
if [[ "${1:-}" == team-render ]]; then
    shift
    tools_dir="$resource/../EditingPlugins"
    read -r renderer_sha < "$tools_dir/renderer.sha256"
    [[ "$renderer_sha" =~ ^[0-9a-f]{64}$ ]]
    renderer="$base/team-$renderer_sha"
    if [[ ! -d "$renderer/node_modules/@remotion/renderer" ]]; then
        actual="$(/usr/bin/shasum -a 256 "$tools_dir/renderer.tgz")"
        [[ "${actual%% *}" == "$renderer_sha" ]]
        team_stage="$(/usr/bin/mktemp -d "$base/.team.XXXXXX")"
        trap 'rm -rf "$team_stage"' EXIT
        /usr/bin/tar -xzf "$tools_dir/renderer.tgz" -C "$team_stage"
        if /bin/ln -sh "$team_stage" "$renderer" 2>/dev/null; then trap - EXIT; else [[ -d "$renderer/node_modules/@remotion/renderer" ]]; fi
    fi
    export NODE_PATH="$renderer/node_modules"
    exec "$root/bin/node" "$tools_dir/team-render.cjs" "$@"
fi
exec "$root/bin/node" --no-warnings --experimental-strip-types "$resource/bridge.mjs" "$root" "$@"
