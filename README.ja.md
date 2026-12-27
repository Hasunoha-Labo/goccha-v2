# goccha-v2

[English](README.md) · 日本語 · [World Studio](https://github.com/Hasunoha-Labo/world-studio/blob/main/README.ja.md)

goccha-v2は**世界モデルを有するボクセルシミュレーションアドベンチャー**です。現在は開発中です。シードから生成した地方で、家の並ぶ町から旅に出て、モンスターと戦い、店で売り買いし、地下に潜って探索できます。地形とそこに暮らす人々の行動が影響し合い、時間とともに変化する世界を目指しています。

ここでいう世界モデルはゲームの世界そのものをシミュレートする仕組みです。Rustでエンティティ・コンポーネント・システム（ECS）を使って世界の状態を更新し、プレイヤーが観測できるものをGodotで描画します。画面を使わずにテストするときも、プレイヤーが町を歩くときも、同じ規則で世界が動きます。

![瓦屋根の家が並ぶ石畳の通りを歩く、赤いマントの人。歩道に住人が立っている](docs/images/town.jpg)

## ゲームの起動

Appleシリコン搭載のMacか、x86-64のLinuxを使います。Git、rustup、Python 3.11以降、curl、Cリンカーを用意してください。macOSではXcode Command Line Toolsを使います。Rustのバージョンは設定ファイルで1.94.0に指定しています。

```sh
git clone https://github.com/Hasunoha-Labo/goccha-v2.git
cd goccha-v2
python3 tools/godot.py setup
python3 tools/godot.py run
```

`setup` はGodot 4.8の安定版をダウンロードしてファイルを検証します。手元にある場合は実行ファイルのパスを環境変数 `GODOT_BIN` に指定してください。`run` はRustとGodotをつなぐライブラリをビルドし、素材を読み込んでタイトル画面を開きます。「ニューゲーム」から「新しい世界」を選び、地面を左クリックすると主人公が歩きます。画面は日本語です。

## World Studioで描いた地図を歩く

[World Studio](https://github.com/Hasunoha-Labo/world-studio/blob/main/README.ja.md) で道を引いたり地面を高くしたりした世界は、ゲームの中で歩けます。[ゲーム用に保存](https://github.com/Hasunoha-Labo/world-studio/blob/main/README.ja.md#作った地形をゲームで歩く)したファイルをダウンロードフォルダに置き、ゲームの「ニューゲーム」から「描いた地図」を開いてください。地図の名前と作者が並ぶので、選んで旅に出ます。

World Studioの「建物」でつくった家はまだゲームに入りません。町を作り直して土地が変わったため、2026年12月25日までの体験版で保存した地図も開けません。開けない理由は地図を選ぶ画面に表示されます。

## 町の住人の行動を追う

[住人の予定を管理するコード](crates/sim/residents/src/lib.rs) は出発時刻になると、次の目的地への移動を要求します。住人を実際に動かすのは別の処理です。[予定を中断するテスト](crates/sim/src/explore/world/routine.rs) では、足止めされたり、その場を追われたりした住人の行動を確かめます。

| ディレクトリ | 役割 |
| --- | --- |
| [crates/sim](crates/sim/) | [シードから地方を生成](crates/sim/src/explore/surface/plan.rs)し、住人、アイテム、戦闘、保存する世界の状態を更新します。 |
| [crates/map](crates/map/) | 地図のファイル形式を定め、描いた地図を検査し、どのマスを歩けるかを判定します。 |
| [crates/water](crates/water/) と [crates/rock](crates/rock/) | 水の流れと、地下の岩壁の形を計算します。 |
| [crates/lab](crates/lab/) | 画面を使わずに戦闘を繰り返し、数値の案を比べます。 |
| [content](content/) | 住人やダンジョンの中身など、ゲームのデータを定義します。 |
| [crates/bridge](crates/bridge/) | GDExtensionでRustとGodotをつなぎます。 |
| [client](client/) | 世界の描画、キャラクターの動き、入力を扱います。 |

## シミュレーションと画面のテスト

```sh
cargo test --locked -p goccha-sim --lib
python3 tools/godot.py smoke felled_on_stairs
```

最初のコマンドにGodotは不要です。次のコマンドでは、探索画面でキャラクターが階段に倒れたときに体や装備がどう止まるかを調べます。この場面のテストに成功すると `GOCCHA_TEST_OK` と表示されます。着る装備と効果音のテストの一部は、公開していない素材の制作ツールや記録を使うため、公開版では動きません。

## 公開範囲と素材

2026年12月26日のコミット `5518d4ec` をもとに、実行に使うコード、ゲームのデータ、素材、テストを収録しました。内部のビルド環境や素材の制作ツールは含みません。[音声の出典](client/assets/v1/audio/LICENSES.md)、[フォントの利用条件](client/assets/v1/fonts/LICENSES.txt)、[M PLUSのライセンス](client/assets/OFL.txt) もご覧ください。

[住人の予定だけを試す](https://github.com/Hasunoha-Labo/research/blob/main/goccha-v2/README.ja.md) · [ハスノハLabo](https://github.com/Hasunoha-Labo)
