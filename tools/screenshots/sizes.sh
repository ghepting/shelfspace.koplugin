#!/usr/bin/env bash
# Opens ShelfSpace at the screen sizes of common e-readers and checks that every tab fits, saving a screenshot of each.
#
#   tools/screenshots/sizes.sh /path/to/KOReader.app            every size below
#   tools/screenshots/sizes.sh /path/to/KOReader.app clara      one of them
#
# Each size runs headless (SDL_VIDEODRIVER=dummy) in its own data folder against the sample library, all of them at once. The shots land in
# <work>/<name>/; a tab that runs off the screen prints FAIL and the script exits 1.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
app="${1:?usage: sizes.sh <KOReader.app or koreader binary> [name]}"
bin="$app"; [ -d "$app" ] && bin="$app/Contents/MacOS/koreader"
[ -x "$bin" ] || { echo "sizes.sh: cannot run $bin" >&2; exit 1; }
only="${2:-}"

# name width height dpi colour: pixels and dots per inch of the device's screen, and whether it shows colour. The layout differs a little
# without it (a rule under each row instead of a tint), so there are some of each.
SIZES="
libra 1264 1680 300 true
clara 1072 1448 300 true
sage 1440 1920 300 false
elipsa 1404 1872 227 false
paperwhite 758 1024 212 false
basic6 600 800 167 false
basic6-colour 600 800 167 true
landscape 1680 1264 300 true
landscape-basic6 800 600 167 true
landscape-elipsa 1872 1404 227 false
"

work="$(mktemp -d "${TMPDIR:-/tmp}/shelfspace-sizes.XXXXXX")"
work="$(cd "$work" && pwd -P)"

# One size: its own data folder and library, run headless. The sizes do not share anything, so they all run at once.
run_size() {
    local name="$1" w="$2" h="$3" dpi="$4" colour="$5" dir="$work/$1"
    mkdir -p "$dir/home/plugins" "$dir/shots"
    "$repo/tools/screenshots/make-library.sh" "$dir" > /dev/null
    ln -s "$repo/shelfspace.koplugin" "$dir/home/plugins/shelfspace.koplugin"
    cp -R "$repo/tools/screenshots/sizedriver.koplugin" "$dir/home/plugins/"
    cat > "$dir/home/settings.reader.lua" <<S
return {
    ["home_dir"] = "$dir/Books",
    ["lastdir"] = "$dir/Books",
    ["start_with"] = "filemanager",
    ["color_rendering"] = $colour,
    ["quickstart_shown_version"] = 99999999999,
}
S
    SDL_VIDEODRIVER=dummy KO_HOME="$dir/home" SHOT_OUT="$dir/shots" \
        EMULATE_READER_W="$w" EMULATE_READER_H="$h" EMULATE_READER_DPI="$dpi" "$bin" > "$dir/run.log" 2>&1 || true
}

while read -r name w h dpi colour; do
    [ -n "$name" ] || continue
    [ -z "$only" ] || [ "$only" = "$name" ] || continue
    run_size "$name" "$w" "$h" "$dpi" "$colour" &
done <<< "$SIZES"
wait

# The results, in the order of the list.
status=0
while read -r name w h dpi colour; do
    [ -n "$name" ] || continue
    [ -z "$only" ] || [ "$only" = "$name" ] || continue
    dir="$work/$name"
    if ! grep -q "sizedriver: done" "$dir/run.log"; then
        echo "FAIL  $name ($w x $h at $dpi dpi): the check did not finish; see $dir/run.log"; status=1; continue
    fi
    if grep -q "SIZE FAIL" "$dir/run.log"; then
        echo "FAIL  $name ($w x $h at $dpi dpi)"; grep "SIZE FAIL" "$dir/run.log" | sed -E 's/^[0-9\/:-]+ [A-Z]+ +/      /'; status=1
    else
        echo "ok    $name ($w x $h at $dpi dpi)"
    fi
done <<< "$SIZES"
echo "screenshots: $work"
exit $status
