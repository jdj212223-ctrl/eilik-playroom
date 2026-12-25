#!/bin/zsh
# Builds one mod jar for Fabric, Forge and NeoForge, Minecraft 1.20.1 and newer. Needs only a JDK, 17 or newer.
set -e
cd "${0:A:h}"
B=$(mktemp -d); trap 'rm -rf "$B"' EXIT
mkdir -p "$B/stubs" "$B/out" "$B/test" build
javac --release 17 -d "$B/stubs" $(find stubs -name '*.java')
javac --release 17 -Xlint:-options -cp "$B/stubs" -d "$B/out" src/eilikmod/*.java
javac --release 17 -cp "$B/out" -d "$B/test" test/eilikmod/ReactionsTest.java
java -cp "$B/out:$B/test" eilikmod.ReactionsTest
cp -R resources/. "$B/out/"
jar --create --file build/eilik-minecraft-1.5.0.jar -C "$B/out" .
echo "Built minecraft-mod/build/eilik-minecraft-1.5.0.jar"
