# キーマップを変える依頼の手順（作業のセッション向け）

けんさんから「このキーをこう変えたい」が台帳の件として来たときの、1 件の流れ。台帳の番号（D-xxxx）は問いの `--ledger` に使う。
リポジトリは `~/dev/zmk-config-AroundFortyRB`、gh は必ず `-R Ken8712/zmk-config-AroundFortyRB`（付けないと上流に行く）。
キーの呼び方・触らない所・試験の決まりは `.github/copilot-instructions.md` が正。けんさんへの文のキー名はその「キーの呼び方」で書く。

## 守ること（先に）
- けんさんへの問いは q で出す: `node ~/.claude/rules/questions/q.mjs add --draft --session <自分の名前> --ledger D-xxxx --kind ok|choose …`。番号を Deal に SendMessage で渡す。答えを受けたら `q.mjs received <番号>`
- けんさんの手を借りること（キーボードを挿す・リセットを 2 回押す・iPad で試す・gpd を起こす）は、Deal への頼み（③）にする。Deal が 🫱 の頼みにする。自分で頼みの文を q で出さない
- **書き込み（gpd の `--yes`・iPad への USB・iPad への Bluetooth）は、必ず OK の問いの後だけ**
- **ファームの PR を main に入れるのも、表と図を添えた OK の問いの後だけ**（merge も同じ。道具だけの PR は計画の決まりに従う）。添付は `q.mjs add … --file <md または png のパス>`（何度でも付けられる）
- Copilot に直しを頼むときは、PR のコメントを `@copilot` で始める

## 1 件の流れ（ふだんの道）
1. **台帳**: 依頼の中身を読み、どのキーをどうするかを決める。足りなければ問いで聞く（選ぶ物は q の選ぶ問い）
2. **Issue を書く**（型は下の表。すべて埋める）: `gh issue create -R Ken8712/zmk-config-AroundFortyRB --title … --body-file …`
3. **Copilot に割り当て**: `gh issue edit <n> -R Ken8712/zmk-config-AroundFortyRB --add-assignee @copilot`（割り当てで PR ができる）
4. **PR の差分と Actions を見る**: `gh pr diff <PR> -R …`、`gh pr checks <PR> -R …`（`build` の 3 つと `test` が通ること）。説明に BLE の Kconfig の値の確かめがあるか見る。足りなければ PR にコメントで直しを頼む
5. **表と図**: 先に `git fetch origin`（Copilot の枝は手元に無い）。`bash tools/draw/draw.sh origin/main origin/<PR の枝> <出力の頭>`（枝の名前は `gh pr view <PR> -R … --json headRefName -q .headRefName`。sha でもよい） → `<頭>.md`（変わったキーの表）と `<頭>.png`（変わったレイヤーの前後）。変わりが無ければ md だけ。想定と違うキーが変わっていたら、問いの前に Copilot へ直しを頼む
6. **OK の問い（PR を main に）**: `--kind ok`、`--file <頭>.md --file <頭>.png`。承認の依頼＋リスク（書き込みはまだしない）を書く
7. **main に入れる**: OK の後 `gh pr merge <PR> -R Ken8712/zmk-config-AroundFortyRB --merge`（このリポジトリは merge commit。squash しない。merge 後の main で `build` が通るのを待つ）: `gh run list -R … --branch main --workflow build.yml --limit 1`
8. **版を置く**: `bash tools/publish/publish.sh <run> --pr <PR> --sd-req 0x0123 [--changes <変わった所の md>]`（保管庫の `firmware/latest` に置かれ、Bluetooth 用の zip も一緒に置かれ、前の版は `previous` に回る。run は main の `build` の run 番号）
9. **挿す頼み**: Deal へ頼み（③）: 「キーボードを gpd に USB でつないでください（左右の口を探します）」。その後 `bash tools/flash/flash.sh <run>`（`--list` と同じ。口を探すだけ）で左右の口を確かめる（値 6 なら下の「gpd が眠っているとき」）
10. **書き込みの OK の問い**: `--kind ok`。「右→左の順に書く。ペアリングは消さない」「失敗すると片方が戻らないことがある（値 4・5）」をリスクに
11. **書く**: OK の後 `bash tools/flash/flash.sh <run> --yes`
12. **試しの頼み**: Deal へ頼み（③）: 変えたキーの確かめ方（どのキーを押すと何が出るか）を書いて、試してもらう。評価に日数の要る変更（打ちやすさ・誤爆）は 3 日ほど後に「どうですか」を聞く頼みを足す

## 試しの版の道（main に入れる前に実機で試す）
main の前に実機で試したいとき（D-0117 がこれ）。PR の枝の `build` が通った run を使う。
1. 4〜5 は同じ（PR の差分・Actions・`draw.sh`）。6 の OK の問い（PR を main に）は試しの後
2. 挿す頼み（9）の後、書き込みの OK の問い（10）に「main に入れる前の試しの版」と書く。表と図を添える
3. `AF40_FLASH_ALLOW_BRANCH=1 bash tools/flash/flash.sh <run> --yes`（書くのは `<run>` の成果物で、作業コピーの中身ではない。作業コピーが main でなくても通す。未コミットの変更があれば止まる）
4. 試しの頼み（12）。よければ 6（PR を main に）の OK の問いへ。直すなら PR に頼み、run が変わるので 4 からやり直す
5. main の build の後の `publish.sh`（8）は、main に入れた後にやる（試しの版は latest に置かない）

## Issue の型

| 項目 | 書く中身 |
|---|---|
| ファイル | 直すファイル（ふつうは `config/AroundForty-RB.keymap`） |
| レイヤー | 名前で（iPad・Windows・数字記号…）。番号は括弧で添える |
| キー | 位置の番号（0 から）と呼び方（L1・FnL2・「Q のキー」など）の両方 |
| 期待の動き | 押す・押したまま・2 つ同時ごとに、前と後の動き |
| 足す試験 | `tests/<名前>/` に足す 1 件（何を押して何が出るか）。snapshot は手で書く |
| `allowed.txt` に足す行 | `tests/keymap-same/allowed.txt` の「<レイヤーの名前> <位置>  # 理由」（マクロは `macro <名前>`、behavior は `behavior <ノード名>`）。意図して変えるキーだけ |

触らない所（`build.yaml` の settings_reset と右の snippet・`config/west.yml` の commit・`Data/`）は Issue に変更を書かない。

## 入り口のキーを壊さない
`bt` と Setting_Layer には、書き込みの入り口のキーがある。位置 28（右の「,」のキー）・31（左の FnL1）は `&bootloader`（UF2 に入る）。29（右の「.」のキー）・32（左の FnL2）は `&af40_ota`（Bluetooth で書き込む入り口。c0947bb で入った）。動かさない・消さない。変える依頼でここに触るなら、先に問いで確かめる。

## Bluetooth で書く道（iPad から）
gpd が使えないとき（出先など）に使う。入り口は `bt`・Setting_Layer の `&af40_ota`（右＝「.」のキー、左＝FnL2）。
1. ふだんは手順 8 の `--sd-req 0x0123` で Bluetooth 用の zip（`AroundForty-RB_L-ble.zip`・`_R-ble.zip`）も `firmware/latest` に置かれる。後から足すなら `bash tools/publish/publish.sh <run> --zip-only --sd-req 0x0123`。`--sd-req` は `0x0123`（2026-12-07 の gpd からの書き込みで、左右とも `INFO SoftDevice: S140 version 7.3.0`）。ブートローダーを入れ替えて SoftDevice が変わった時だけ、書き込みで出る `INFO SoftDevice:` の行から値を引き直す
2. 頼み（③）: 「iPad で zip を取って、入り口のキーを押して書き込んでください」。書く前に OK の問い。右→左の順。頼みの文に次を必ず書く（設計書 §4.3、`firmware/latest/版.md` と同じ）
   - 押す前に確かめる: 押すのが右（`bt` のレイヤーの「.」）か左（FnL2）か、アプリで選ぶ zip がその側の物か（右の zip を左に入れない）。アプリの一覧に出る名前は「AdaDFU」（2026-12-07 けんさんの画面で確認）
   - アプリ（Nordic の「nRF Device Firmware Update」）の Settings で「Packet Receipt Notifications」を ON・数 6（既定のままでは中身を送る段で落ちた。ON・6 で左右とも通った、2026-12-07。約 2.2kB/s で 2〜3 分）。iPad はすぐ横に。USB はつないだままでよい
   - Bluetooth の待ちに入った側は時間切れが無く、待ち続ける
   - 繋がらない時（中身を送る前）は、その側のリセットを 1 回押す（前の版のまま起動する見込み。未確かめ）
   - 中身を送る段で落ちた時は、前の版も消えている（2026-12-07 の右で実測: アプリの区画が消え、リセットでは起動しない）。2 回押しで USB の bootloader に入れ、`firmware/latest` の uf2 を iPad の「ファイル」か gpd で写すまで、その側は使えない。だから Bluetooth の試しは、USB で戻せる物（gpd か iPad と USB の線）が手元にある時だけ
   - 1 台目（右）で駄目だったら 2 台目（左）は試さない
3. 試しの頼み（12）

## gpd が眠っているとき（flash.sh の値 6）
`flash.sh` が値 6 で止まったら何も送っていない。Deal に頼む（③）:
「gpd の電源ボタンを押して起こしてください。起きたら教えてください」。起きたと返ってから同じコマンドをもう一度。

## flash.sh の終わりの値
0 済み／1 この道具の失敗（何も書いていない。出力を読む）／2・3 何も書いていない／4 書いた側が戻らない／5 BOOT の後で止まった（4・5 は出力の `STATUS` の行で左右の状態を見て、けんさんへ報告）／6 gpd に届かない（上）／7 gpd がロック中（何もしていない。少し待つ）／255 ssh が切れた（状態不明。`flash.sh <run> --list` で確かめる）。
