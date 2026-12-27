# goccha-v2

English · [日本語](README.ja.md) · [World Studio](https://github.com/Hasunoha-Labo/world-studio)

goccha-v2 is a **voxel simulation adventure built around a world model**, currently in development. Set out from a town lined with houses and explore a region generated from a seed. You can fight monsters, trade in shops and go underground. Our goal is to simulate how terrain, inhabitants and their actions shape the world over time.

The world model is the game's executable simulation. Rust advances the world using an entity component system. Godot renders what the player can observe. Both a headless test and a player walking through town use the same simulation rules.

![A person in a red cape walks up a cobbled street between tiled houses. A resident stands on the pavement.](docs/images/town.jpg)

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

You can walk through land you have shaped in [World Studio](https://github.com/Hasunoha-Labo/world-studio), such as a new road or a raised hill. [Save it for the game](https://github.com/Hasunoha-Labo/world-studio#walk-through-your-land-in-the-game) and keep the file in your Downloads folder. In the game, choose **ニューゲーム** (new game), then **描いた地図** (drawn map). The game lists each map with its title and author. Pick one to set out.

Houses made with World Studio's **建物** (building) tools do not go into the game yet. The town has been rebuilt and the land has changed, so maps saved from previews up to 25 December 2026 do not open either. The map screen says why a file cannot be played.

## Follow a resident through town

Start in [the schedule planner](crates/sim/residents/src/lib.rs). It requests a destination when a resident needs to leave. The simulation handles movement separately. [The interruption tests](crates/sim/src/explore/world/routine.rs) exercise what happens when a resident is delayed or driven away.

| Directory | What it does |
| --- | --- |
| [crates/sim](crates/sim/) | [Generates the region from a seed](crates/sim/src/explore/surface/plan.rs) and updates residents, items, combat and persistent world state. |
| [crates/map](crates/map/) | Defines the map file format, checks drawn maps and decides which tiles can be walked. |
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

The first command runs without Godot. The second checks how characters and their equipment settle on stairs in the exploration scene. Look for `GOCCHA_TEST_OK`. It exercises a specific scene, not the entire game. Some tests of worn equipment and sound effects need asset production tools or records that are not published, so they do not run in this copy.

## Source and credits

This snapshot starts from development commit `5518d4ec` of 26 December 2026. It includes runtime code, game content, assets and tests. Internal build infrastructure and asset production tools are omitted. See the [audio credits](client/assets/v1/audio/LICENSES.md), [font notices](client/assets/v1/fonts/LICENSES.txt) and [M PLUS license](client/assets/OFL.txt).

[Try the schedule planner on its own](https://github.com/Hasunoha-Labo/research/tree/main/goccha-v2) · [Hasunoha Labo](https://github.com/Hasunoha-Labo)
