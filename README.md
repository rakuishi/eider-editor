# <img src=".github/icon.png" width="40" height="40" alt="" align="top"> EiderEditor

日常の開発業務で使う機能だけに絞った、軽くてシンプルな macOS 用テキストエディタです。名前の由来は、軽い羽毛で知られるケワタガモ（Eider）です。

## 特徴

- 軽さを優先した作り：数十万行のファイルでも、スクロールや入力が重くなりません
- Liquid Glass に対応：タブはシステム標準のウインドウタブを使い、ライト・ダークの切り替えにも対応しています
- 複数カーソル：⌘D で同じ文字列の次の一致を選択に加え、まとめて編集できます。⇧⌘D ですべての一致を一度に選択できます
- 簡単な色分け：Markdown と、Swift・Kotlin・JavaScript / TypeScript・Ruby・Python・Go・シェル・CSS / SCSS・JSON・YAML のコードに色を付けます。軽さを優先して 1 行ずつ判定するため、複数行のコメントや文字列は 2 行目から普通のコードとして色が付きます
- コンフリクトを読みやすく表示：コンフリクトマーカーの行に、どちら側の内容か（現在の内容・取り込む内容など）とブランチ名をチップで表示します
- 改行コードを保つ：開いたファイルの改行コード（LF・CRLF・CR）のまま保存します。変えたいときは、ステータスバーの改行コードをクリックするか、メニューの「ファイル > 改行コード」で LF か CRLF を選びます
- 見えない制御コードを表示：ESC や NUL、ゼロ幅スペース、文字の向きを変える制御文字など、そのままでは見えない文字を、赤い枠の略称（ESC・NUL・ZW・RLO など）で表示します
- 未保存の内容を自動で保持：開いていたタブと未保存の内容を自動で保存し、次に起動したときに元どおり復元します。保存し忘れたまま終了しても、内容は失われません

## ショートカット

| 機能 | 操作 |
|---|---|
| 次の一致を選択に追加（複数カーソル） | ⌘D |
| すべての一致を選択 | ⇧⌘D |
| 複数カーソルの解除 | Esc |
| 字下げを 1 段下げる・上げる（選択した行をまとめて。幅はファイルの字下げに合わせます） | Tab / ⇧Tab |
| 検索（Enter で次、Shift+Enter で前、Esc で閉じる） | ⌘F |
| 文字の拡大・縮小・標準サイズ（16pt）に戻す | ⌘+ / ⌘- / ⌘0 |
| 直前に閉じたファイルを開き直す（続けて押すと、さらに前に閉じたファイル） | ⇧⌘T |
| タブの切り替え | ⇧⌘[ / ⇧⌘] / ⌘1〜⌘9 |

## 動作環境

- macOS 26 以降
- 表示言語：日本語・英語（Mac の言語設定に合わせます）
- ビルドには Xcode が必要です

## ビルド

`EiderEditor.xcodeproj` を Xcode で開き、スキーム `EiderEditor` でビルド・実行・テスト（⌘B / ⌘R / ⌘U）できます。ターミナルからは次のコマンドを使います。

```bash
make build    # リリースビルドして build/EiderEditor.app を作成します
make debug    # デバッグビルドします
make run      # 作成して起動します
make install  # 作成して /Applications に入れて起動します（起動中なら先に終了します）
make test     # ユニットテスト（EiderCore）を実行します
make clean    # ビルド結果を削除します
```

アプリ本体は Xcode プロジェクト、UI に依存しない中核ロジック（EiderCore）とそのテストは Swift Package（`Package.swift`）で管理しています。Xcode のアプリは EiderCore を部品として使います。`EiderEditor/` のファイルはフォルダごと Xcode に同期されるので、ファイルを足してもプロジェクトの設定を直す必要はありません。

## デバッグ用スナップショット

デバッグビルド（Xcode の Debug、または `make debug`）では、環境変数を指定するとウインドウの中身を PNG に書き出せます。画面収録の権限がなくても使えます。

| 環境変数 | 内容 |
|---|---|
| `EIDER_SNAPSHOT=<ディレクトリ>` | 起動後にウインドウを撮影して終了します |
| `EIDER_DEMO=1` | ⌘D・日本語入力・検索バーを自動で実演して撮影します |
| `EIDER_SCROLL_END=1` | 末尾までスクロールし、かかった時間を測ります |

デバッグビルドも本番と同じ `session.json` を使います。実行する前に `session.json` をバックアップしておいてください。

## 構成

```
EiderEditor.xcodeproj              アプリの Xcode プロジェクト
Package.swift                      EiderCore とそのテストの Swift Package
Sources/
  EiderCore/                       UI に依存しないロジック（ユニットテストの対象）
    LineIndex.swift                行の先頭位置の索引。編集した箇所だけを差分で更新します
    Caret.swift                    複数カーソルの操作、一致の検索、単語の判定
    TextMotion.swift               カーソルの移動先と削除範囲の計算、コンフリクトマーカーの判定
    Newlines.swift                 改行コードの判定と統一
    Markdown.swift                 Markdown の行ごとの解析（色分け用）
    Syntax.swift                   コードの行ごとの解析（色分け用）。言語ごとのキーワードの表
    ControlCharacters.swift        略称で表示する制御コードの判定
    Indentation.swift              字下げの幅の判定と、Tab / ⇧Tab の編集
EiderEditor/                       アプリ本体（AppKit）
  App/                             アプリ全体
    main.swift                     起動の入口
    AppDelegate.swift              起動と終了、セッションの復元、キー操作の監視
    MainMenu.swift                 メニュー
    Settings.swift                 設定と色
  Window/                          ウインドウとその上の部品
    EditorWindowController.swift   ウインドウ（= タブ）、タイトル、閉じるときの確認
    EditorViewController.swift     1 タブ分の画面。保存、検索、Git の表示、キャッシュ
    FindBarView.swift              検索バーの見た目
    StatusBarView.swift            フッター
  Editor/                          文字の表示と編集
    EditorTextView.swift           NSTextView の拡張。複数カーソル、日本語入力、チップの描画
    GutterView.swift               行番号
    FindController.swift           検索の処理とハイライト
    SyntaxHighlighter.swift        見えている範囲に Markdown とコードの色を付けます
    ControlCharacterDisplay.swift  制御コードを略称で表示します
  Services/                        画面の外の処理
    FileIO.swift                   UTF-8 の読み書きと改行コード
    GitService.swift               ブランチ名と、merge / rebase 中かどうかの判定
    SessionStore.swift             session.json とキャッシュの読み書き
    DebugSnapshot.swift            開発用（デバッグビルドのみ）
  Resources/                       コード以外のファイル
    AppIcon.icon/                  アプリのアイコン（Icon Composer）。ビルド時に Xcode が変換して入れます
    Info.plist                     ビルド設定に書けない項目（開けるファイルの種類など）だけ
    Localizable.xcstrings          画面に出る文字列の翻訳（英語が基準、日本語訳）
    InfoPlist.xcstrings            Info.plist の文字列の翻訳
.github/icon.png                   README に載せるアイコンの画像（AppIcon.icon から書き出したもの）
Tests/EiderCoreTests/              EiderCore のユニットテスト
```
