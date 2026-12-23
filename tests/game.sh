#!/bin/sh
# Game rule tests: each case in game/ssqc/gametest.qc runs on its own
# headless dedicated server, with server-side bots as the players. They all
# run at once, so this takes as long as the slowest case.
#
#   tests/game.sh <bin-dir> [case...]     (default: every case)
#
# Needs ericw-tools like map_pipeline.sh; exits 77 (skipped) without them,
# except on CI.
set -eu

bin=${1:?usage: game.sh <bin-dir> [case...]}
shift
[ $# -gt 0 ] || set -- grenade firerate emptyweapon mega teleport \
	fraglimit_tie forfeit matchover matchfile
root=$(cd "$(dirname "$0")/.." && pwd)
tools=${ERICW_TOOLS:-$root/deps/ericw-tools/bin}
if [ ! -x "$tools/qbsp" ]; then
	echo "SKIP: ericw-tools not found in $tools (run tools/fetch-ericw-tools.sh)"
	[ -z "${CI:-}" ] || exit 1
	exit 77
fi

base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
FTEQCC="$bin/fteqcc" ERICW_TOOLS="$tools" "$root/tools/build-game-data.sh" "$base/data" > "$base/build.log" 2>&1 || {
	cat "$base/build.log"
	exit 1
}

# Each server gets its own game folder, for the match files it writes, and
# port. sv_maxtic makes it tick as often as with clients connected.
port=$((28000 + $$ % 900))
pids=
for name; do
	port=$((port + 1))
	mkdir -p "$base/$name"
	cp -R "$base/data" "$base/$name/base"
	timeout 60 "$bin/ravage-sv" -basedir "$base/$name" -nohome +set sys_colorconsole 0 \
		+set sv_port "$port" +set sv_maxtic 0.0139 +set rv_gametest "$name" \
		+map duel_graybox > "$base/$name.log" 2>&1 </dev/null &
	pids="$pids $!"
done

# A case passes if it says so and its server then exits cleanly.
fail=0
for name; do
	pid=${pids# }
	pid=${pid%% *}
	pids=${pids# }
	pids=${pids#"$pid"}
	status=0
	wait "$pid" || status=$?
	if [ "$status" -eq 0 ] && grep -a "^RAVAGE gametest: ok $name\$" "$base/$name.log"; then
		continue
	fi
	echo "FAIL $name (server exit status $status)"
	cat "$base/$name.log"
	fail=1
done
exit $fail
