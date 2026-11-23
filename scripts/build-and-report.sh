#!/bin/sh
# Builds the shell and records a plain-text result, so the outcome can be read
# from a file instead of a terminal that may be wedged.
cd /run/media/raf/Z/Willow-Canopy || exit 1
out=/run/media/raf/Z/Willow-Canopy/build-status.txt
NO_COLOR=1 ninja -C /home/raf/canopy-build >/run/media/raf/Z/Willow-Canopy/build-log.txt 2>&1
code=$?
{
    echo "exit=$code"
    echo "errors:"
    grep -E "error:" /run/media/raf/Z/Willow-Canopy/build-log.txt | head -8
    echo "tail:"
    tail -n 4 /run/media/raf/Z/Willow-Canopy/build-log.txt
} >"$out"
