# goccha-v2

English · [日本語](README.ja.md) · [World Studio](https://github.com/Hasunoha-Labo/world-studio)

goccha-v2 is a **voxel simulation adventure built around a world model**, currently in development. Start at the edge of a town and explore a region generated from a seed. You can fight monsters, trade in town and go underground. Our goal is to simulate how terrain, inhabitants and their actions shape the world over time.

The world model is the game's executable simulation. Rust advances the world using an entity component system. Godot renders what the player can observe. Both a headless test and a player walking through town use the same simulation rules.

## Run the game

Use an Apple silicon Mac or x86-64 Linux with Git, rustup, Python 3.11 or newer, curl and a C linker. On macOS install the Xcode Command Line Tools. The toolchain file selects Rust 1.94.0.

```sh
git clone https://github.com/Hasunoha-Labo/goccha-v2.git
cd goccha-v2
python3 tools/godot.py setup
python3 tools/godot.py run
```

Setup downloads the pinned Godot 4.8 stable editor and checks the archive. To use a local copy, set `GODOT_BIN` to its executable. The run command builds the Rust bridge, imports the client assets and opens the title screen. Choose **ニューゲーム** (new game), then **新しい世界** (new world), and left-click the ground to walk. The game's interface is in Japanese.

## Walk through a map drawn in World Studio

You can walk through land you have shaped in [World Studio](https://github.com/Hasunoha-Labo/world-studio), such as a new road or a raised hill. The preview starts with an inn that has rooms, so [clear it before you draw](https://github.com/Hasunoha-Labo/world-studio#walk-through-your-land-in-the-game). Save the world to a file. In the game, choose **ニューゲーム** (new game), then **描いた地図** (drawn map). The game lists the maps in your Downloads folder. Pick one to set out.

Worlds with rooms or furniture do not open yet. The map screen says why a file cannot be played.

## Follow a resident through town

Start in [the schedule planner](crates/sim/residents/src/lib.rs). It requests a destination when a resident needs to leave. The simulation handles movement separately. [The interruption tests](crates/sim/src/explore/world/routine.rs) exercise what happens when a resident is delayed or driven away.

| Directory | What it does |
| --- | --- |
| [crates/map](crates/map/) | Generates the region from a seed. |
| [crates/sim](crates/sim/) | Updates residents, items, combat and persistent world state. |
| [crates/water](crates/water/) and [crates/rock](crates/rock/) | Compute how water flows and how underground rock walls are shaped. |
| [crates/lab](crates/lab/) | Compares balance changes by running battles without a screen. |
| [content](content/) | Defines game data, including residents and dungeon contents. |
| [crates/bridge](crates/bridge/) | Connects Rust and Godot through GDExtension. |
| [client](client/) | Draws the world, animates characters and handles input. |

## Test the simulation and the client

```sh
cargo test --locked -p goccha-sim --lib
python3 tools/godot.py smoke felled_on_stairs
```

The first command runs without Godot. The second checks how characters and their equipment settle on stairs in the exploration scene. Look for `GOCCHA_TEST_OK`. It exercises a specific scene, not the entire game.

## Source and credits

This snapshot starts from development commit `ca52a4a0` of 25 December 2026. It includes runtime code, game content, assets and tests. Internal build infrastructure and asset production tools are omitted. See the [audio credits](client/assets/v1/audio/LICENSES.md), [font notices](client/assets/v1/fonts/LICENSES.txt) and [M PLUS license](client/assets/OFL.txt).

[Try the schedule planner on its own](https://github.com/Hasunoha-Labo/research/tree/main/goccha-v2) · [Hasunoha Labo](https://github.com/Hasunoha-Labo)
