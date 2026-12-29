#!/bin/bash
# Uses the example apps on a Linux screen without a monitor, and leaves pictures of them in `shots`.
export DISPLAY=:9 XDG_RUNTIME_DIR=$RUNNER_TEMP PATH=$RUNNER_TEMP/fake:$PATH
root=$PWD; mkdir -p shots "$RUNNER_TEMP/fake"; cd shots
Xvfb :9 -screen 0 1000x900x24 > /dev/null 2>&1 & sleep 1
openbox > /dev/null 2>&1 & sleep 1

# A desktop's file dialog and colours, which this machine does not have.
cat > "$RUNNER_TEMP/fake/zenity" <<END
#!/bin/sh
sleep 1; echo $root/template/icon.png
END
printf '#!/bin/sh\necho "(<<uint32 %s>>,)"\n' '$(cat "$RUNNER_TEMP/dark")' > "$RUNNER_TEMP/fake/gdbus"
chmod +x "$RUNNER_TEMP"/fake/*; echo 2 > "$RUNNER_TEMP/dark"

open() { "$root/examples/$1/build/linux/$2/${2,,}" > "$1.log" 2>&1 & pid=$!; w=$(xdotool search --sync --onlyvisible --name "^$2$" | tail -1); sleep "${3:-1.5}"; }
click() { xdotool mousemove --window "$w" "$1" "$2" sleep 0.1 click 1; sleep "${3:-0.6}"; }
type() { xdotool type --delay 20 "$1"; sleep 0.5; }
key() { xdotool key --delay 30 "$@"; sleep 0.5; }
shot() { import -window "$w" "$1.png"; }
quit() { xdotool windowclose "$w"; sleep 0.7; if kill -0 $pid 2>/dev/null; then echo "$1 still runs"; kill $pid; fi; }

open tasks Tasks
xprop -id "$w" WM_CLASS; ps -o rss=,nlwp= -p $pid
click 382 34 1; type "Buy oat milk"; shot tasks-new; key Return; sleep 1; shot tasks-added
click 200 84; type "oat"; shot tasks-find
key ctrl+a BackSpace; xdotool mousemove --window "$w" 200 500 click --repeat 15 --delay 20 5; sleep 1; shot tasks-scrolled
click 200 300 1; shot tasks-open; click 200 300; type "Line one"; key Return; type "Line two"; shot tasks-note
key Escape; sleep 0.6; click 315 735 1; shot tasks-settings
echo 1 > "$RUNNER_TEMP/dark"; xdotool windowminimize "$w"; sleep 0.5; xdotool windowactivate "$w"; sleep 1.2; shot tasks-dark
quit tasks
open tasks Tasks; shot tasks-again; quit tasks
echo 2 > "$RUNNER_TEMP/dark"

open weather Weather 4; shot weather; quit weather
open photos Photos 6; shot photos; ps -o rss=,nlwp= -p $pid
click 382 34 3; shot photos-picked
click 330 130 1; click 60 34 1; shot photos-back
click 200 400 4; shot photos-open
quit photos
find ~/.local/share ~/.cache -path '*onevein*' -type f | head -20; tail -n 5 ./*.log
