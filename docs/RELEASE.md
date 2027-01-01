# i3modoki リリース手順

配布先は [GitHub Releases](https://github.com/nyushi/i3modoki/releases) と [Homebrew Tap](https://github.com/nyushi/homebrew-tap/blob/main/Casks/i3modoki.rb) です。GitHub に署名済み ZIP を公開し、再ダウンロードしたファイルを検証してから Tap を更新します。Cask はアプリ本体だけをインストールします。

## 1. 変更内容と版番号を確認する

- Apple Silicon の Mac で、Swift、Git、GitHub CLI が使えることを確認します。リポジトリのルートから作業します。
- `git status -sb`、`git diff`、`git diff --cached` で変更を確認します。未追跡のソースもビルドされ得るため、公開対象の新規ファイルと作業用ファイルを区別します。
- `origin` が本体の公開リポジトリを指し、`main` がリモートの最新変更を取り込んでいることを確認します。新しいタグと Release がまだ存在しないことを確認します。
- [Info.plist](../packaging/Info.plist) の `CFBundleShortVersionString` を更新し、`CFBundleVersion` を増やします。[README](../README.md) と [START.md](../packaging/START.md) の見出しも合わせます。タグは `vX.Y.Z`、Cask の版番号は `X.Y.Z` です。
- [配布用設定](../packaging/i3modoki.json) と案内文を確認します。個人のアプリ割り当て、ログ、端末固有のパス、認証情報、署名用ファイルは配布しません。コミットのメールアドレスは本体・Tap ともに GitHub の非公開用アドレスを使います。

## 2. テストして専用の出力先にビルドする

[package.sh](../package.sh) は既存の設定を保持し、旧名の設定も引き継ぎます。さらに ZIP は出力先の親に作成されます。設定や過去の ZIP の内容が混ざらないよう、親ディレクトリから毎回新しく作ります。

現在は Apple Development 署名で、未公証です。配布ビルドは `--release` を必須とし、本人の有効な証明書の SHA-1 フィンガープリントを、Git 管理外の `.local/signing-identity` に1行で保持します（証明書を変更する場合は本人が確認した値で更新）。署名候補が複数でも他の証明書やアドホック署名に切り替えず、固定した証明書が利用できないとビルドを中止します。実際の署名証明書との一致をアプリ本体と展開後の ZIP の両方で検証します。値・秘密鍵・キーチェーンの出力を文書やリリースノートに貼り付けないでください。証明書は署名済みアプリに含まれ、署名者の情報が確認可能になります。

以下は同じシェルで順に実行します。失敗したら原因を確認し、以降の公開作業を止めます。

```sh
set -eu
sh check.sh test
version=$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)
tag="v$version"
work=$(mktemp -d "$PWD/.local/release.XXXXXX")
asset="i3modoki-$version-macOS-arm64.zip"
archive="$work/$asset"
I3MODOKI_OUT="$work/app" sh package.sh --release
```

変更に応じて [実機テスト](../README.md#実機テストモード) も行います。ログイン時の起動など、システム設定を変更する試験は自動テストと分け、実施できなかった項目を記録します。

## 3. 配布する ZIP 自体を検証する

```sh
unzip -Z1 "$archive"
unzip -q "$archive" -d "$work/check"
app="$work/check/i3modoki.app"
codesign --verify --deep --strict --verbose=2 "$app"
plutil -lint "$app/Contents/Info.plist"
cmp packaging/Info.plist "$app/Contents/Info.plist"
cmp packaging/i3modoki.json "$work/check/i3modoki.json"
cmp packaging/START.md "$work/check/START.md"
lipo -verify_arch arm64 "$app/Contents/MacOS/i3modoki"
shasum -a 256 "$archive"
```

一覧のトップレベルは `i3modoki.app`、`i3modoki.json`、`START.md` の3点です。アプリ内部にも不要なファイルがないか確認します。テスト済みのコードと公開する差分が一致することを確認し、変更した場合は新しい出力先で再ビルド・再検証します。

## 4. 本体と GitHub Release を公開する

ここからは公開操作です。公開が承認されたときだけ進めます。

1. 公開対象だけをファイル単位でステージし、`git diff --cached --check` と `git diff --cached` で確認します。意図しない差分がなければ `main` にコミットします。
2. `$work/notes.md` に変更点、更新前の旧版終了、設定の保持、対象環境、署名・公証の状況、手順3で得た ZIP の SHA-256 を記載します。現行の配布対象は Apple Silicon、macOS 13 以降です。
3. リリース対象のコミットを確認してからタグを作成し、検証済みの ZIP だけを添付します。

```sh
git tag "$tag"
git push --atomic origin main "refs/tags/$tag"
gh release create "$tag" -R nyushi/i3modoki --verify-tag \
  --title "i3modoki $version" --notes-file "$work/notes.md" "$archive"
gh release download "$tag" -R nyushi/i3modoki \
  --pattern "$asset" --dir "$work/download"
cmp "$archive" "$work/download/$asset"
shasum -a 256 "$work/download/$asset"
```

## 5. Homebrew Tap を更新する

1. 別リポジトリ `nyushi/homebrew-tap` の最新の `Casks/i3modoki.rb` を取得します。通常の更新では `version` と `sha256` だけを変更します。ハッシュは手順4で取得した公開 ZIP のものを使います。
2. Cask の URL が今回のタグとファイル名に展開されることを確認します。Tap のルートで `ruby -c Casks/i3modoki.rb` を実行し、差分を確認します。
3. Tap の変更をコミットして公開します。GitHub Contents API を使う場合は取得時のファイル SHA を更新条件に使います。競合したら最新の内容を再取得し、他の変更を保持します。
4. 公開された Cask を再取得し、版番号、URL、SHA-256 を照合します。本体のタグ、Release、Tap のリンクと検証結果を報告します。

既存ユーザーの更新コマンドは `brew upgrade --cask nyushi/tap/i3modoki` です。

## 途中で失敗した場合

- タグの公開後に失敗したら、リモートのタグが意図したコミットを指すか、Release と添付ファイルがどこまで公開されたかを確認し、未完了の手順から再開します。
- 公開 ZIP の照合に失敗したら Tap の更新を保留します。配布済みの ZIP の差し替えやタグの付け直しは避け、内容を修正する場合は新しい版を作ります。
- Tap の更新だけが失敗した場合は、公開済み ZIP を再確認して Tap の更新のみをやり直します。
