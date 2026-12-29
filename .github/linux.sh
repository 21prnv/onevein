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
printf '#!/bin/sh\necho "$1" > "%s/opened"\n' "$RUNNER_TEMP" > "$RUNNER_TEMP/fake/xdg-open"
printf '#!/bin/sh\necho "(<<uint32 %s>>,)"\n' '$(cat "$RUNNER_TEMP/dark")' > "$RUNNER_TEMP/fake/gdbus"
chmod +x "$RUNNER_TEMP"/fake/*; echo 2 > "$RUNNER_TEMP/dark"

open() { "$root/examples/$1/build/linux/$2/${2,,}" > "$1.log" 2>&1 & pid=$!; w=$(timeout 10 xdotool search --sync --onlyvisible --name "^$2$" | tail -1); sleep "${3:-1.5}"; }
click() { xdotool mousemove --window "$w" "$1" "$2" sleep 0.1 click 1; sleep "${3:-0.6}"; }
type() { xdotool type --delay 20 "$1"; sleep 0.5; }
key() { xdotool key --delay 30 "$@"; sleep 0.5; }
shot() { import -window "$w" "$1.png"; }
quit() { xdotool windowactivate --sync "$w" key alt+F4; sleep 0.7; if kill -0 $pid 2>/dev/null; then echo "$1 still runs"; kill $pid; wait $pid; fi; }

open tasks Tasks
xprop -id "$w" WM_CLASS; ps -o rss=,nlwp= -p $pid
click 382 34 1; type "Buy oat milk"; shot tasks-new; key Return; sleep 1; shot tasks-added
click 200 84; type "oat"; shot tasks-find
key ctrl+a BackSpace; xdotool mousemove --window "$w" 200 500 click --repeat 15 --delay 20 5; sleep 1; shot tasks-scrolled
click 200 300 1; click 200 200; type "Line one"; key Return; type "Line two"; shot tasks-note
key Up Home; type "New "; key shift+Down; shot tasks-marked; key ctrl+c End Return ctrl+v; shot tasks-pasted
xdotool mousemove --window "$w" 45 172 mousedown 1 sleep 0.1 mousemove --window "$w" 60 180 mousemove --window "$w" 80 189 sleep 0.2 mouseup 1; sleep 0.5; shot tasks-dragged
key BackSpace; shot tasks-cut; key ctrl+z; shot tasks-undone; xdotool mousemove --window "$w" 200 600
click 200 270; shot tasks-remind; key Escape; sleep 0.6; shot tasks-escape; click 315 735 1
echo 1 > "$RUNNER_TEMP/dark"; xdotool windowminimize "$w" sleep 0.5 windowactivate "$w"; sleep 1.2; shot tasks-dark
quit tasks
open tasks Tasks; shot tasks-again; quit tasks
echo 2 > "$RUNNER_TEMP/dark"

open weather Weather 1; click 150 38; type "Oslo"; key Return; sleep 3; shot weather; click 378 38 1; shot weather-here; quit weather
open photos Photos 6; shot photos; ps -o rss=,nlwp= -p $pid
click 382 34 3; shot photos-picked; click 330 34 1; shot photos-camera
click 200 400 3; click 215 381; echo "copied: $(timeout 2 xclip -o -selection clipboard)"; click 355 381; shot photos-open; click 30 28 1; shot photos-back
quit photos

# Live changes: the app shows a new version of its code, and stays where it was.
cd "$root/examples/tasks"; ../../bin/onevein run > "$root/shots/live.log" 2>&1 & live=$!
sleep 14; w=$(xdotool search --onlyvisible --name '^Tasks$' | tail -1); click 200 84; type "oat"; shot "$root/shots/live-1"
sed -i.old 's/Search tasks/Find a task/; s/"title", "Tasks"/"title", "My tasks"/' app/app.blood; diff app/app.blood.old app/app.blood; sleep 8
w=$(xdotool search --onlyvisible --name '^Tasks$' | tail -1); shot "$root/shots/live-2"; mv app/app.blood.old app/app.blood
kill $live; pkill -x tasks; cd "$root/shots"; grep -A3 "crash" live.log
find ~/.local/share ~/.cache -path '*onevein*' -type f | head -20; cat "$RUNNER_TEMP/opened"; tail -n 5 ./*.log
