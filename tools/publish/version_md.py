#!/usr/bin/env python3
"""版.md の型。 publish.sh から呼ぶ。

  version_md.py render --run N [--pr N | --commit SHA] [--branch B] [--head-sha SHA] [--changes FILE] [--date TEXT]
  version_md.py set-zip FILE --sd-req 0x...   … 既にある版.md の「無線用の zip」の行を書き換える
"""
import argparse
import re
import sys

ZIP_LINE_HEAD = "- 無線用の zip:"
ZIP_PENDING = ZIP_LINE_HEAD + " まだ無い（`tools/publish/publish.sh <run> --zip-only --sd-req 0x…` で足す）"

TEMPLATE = """run: {run}
# 版 {date}

- 元: {source}
- run: {run}（build の workflow、{date}）
{zip_line}

## 変わった所
{changes}

## 焼き方
どれも書き込みは けんさんの OK の後。右 → 左の順。`settings_reset.uf2` は使わない（ペアリングが消える）。困った時だけ。

### gpd（今までどおり）
- openclaw で `bash tools/flash/flash.sh {run} --yes`（左右の口を探して書く。まず `--list` で確かめる）

### iPad の USB
- 左右とも、リセットを 2 回押して USB の bootloader に入れ、出てきたドライブに `AroundForty-RB_R.uf2`（右）、`AroundForty-RB_L.uf2`（左）を「ファイル」で写す（`firmware/latest` の uf2）

### iPad の Bluetooth
- iPad に Nordic の「nRF Device Firmware Update」を入れ、`AroundForty-RB_R-ble.zip`（右）、`AroundForty-RB_L-ble.zip`（左）を選ぶ（zip が latest に無い時は `publish.sh {run} --zip-only --sd-req 0x…` で作る）
- アプリの Settings で「Packet Receipt Notifications」を ON・数 6 にする（既定のままでは中身を送る段で落ちた。ON・6 で左右とも通った、2026-12-07。約 2.2kB/s で 2〜3 分かかる）。iPad はキーボードのすぐ横に。USB はつないだままでよい（落ちた時にすぐ戻せる）
- 入り方: レイヤー bt か Setting_Layer で、右は「.」のキー（右の入り口）、左は FnL2（左の入り口）。押すと、その側が Bluetooth の書き込みの待ちに入る
- 家で試す。1 台ずつ、右 → 左

### Bluetooth の試しが駄目だった時の戻し方と止める条件
- Bluetooth の待ちに入った側は時間切れが無く、待ち続ける
- アプリが繋がらない時（中身を送る前）は、その側のリセットを 1 回押す → 前の版のまま起動する見込み（未確かめ）
- 中身を送る段で落ちた時は、前の版も消えている（2026-12-07 の右で実測。リセットでは起動しない）。2 回押しで USB の bootloader に入れ、`firmware/latest` の uf2 を iPad の「ファイル」か gpd で写すまで、その側は使えない
- だから Bluetooth の試しは、USB で戻せる物（gpd か iPad と USB の線）が手元にある時だけ
- 1 台目（右）で駄目だったら 2 台目（左）は試さない
- どれも書き込みは OK の問いの後。試しは家で

## 戻し方
- 1 つ前の版は 保管庫の `firmware/previous/` の左右の uf2（上の gpd・iPad の USB と同じ手順で焼く）
"""


def render(a):
    if a.pr:
        source = "PR #%s" % a.pr
    elif a.commit:
        source = "commit `%s`" % a.commit
    else:
        source = "不明"
    extra = []
    if a.branch:
        extra.append("枝 `%s`" % a.branch)
    if a.head_sha:
        extra.append("commit `%s`" % a.head_sha[:7])
    if extra:
        source += "（" + "、".join(extra) + "）"
    changes = "キーマップの変わりなし"
    if a.changes:
        with open(a.changes, encoding="utf-8") as f:
            changes = f.read().rstrip("\n") or changes
    return TEMPLATE.format(run=a.run, date=a.date, source=source, changes=changes, zip_line=ZIP_PENDING)


def set_zip(path, sd_req):
    with open(path, encoding="utf-8") as f:
        text = f.read()
    new = "%s `AroundForty-RB_L-ble.zip`・`AroundForty-RB_R-ble.zip`（sd-req %s、`--dev-type 0x0052`、`settings_reset` の zip は作らない）" % (ZIP_LINE_HEAD, sd_req)
    if re.search(r"^" + re.escape(ZIP_LINE_HEAD) + r".*$", text, re.M):
        text = re.sub(r"^" + re.escape(ZIP_LINE_HEAD) + r".*$", lambda m: new, text, count=1, flags=re.M)
    else:
        text = text.rstrip("\n") + "\n" + new + "\n"
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def copy_zip_line(old_path, new_path):
    """古い版.md に zip の行があれば（「まだ無い」でなければ）新しい版.md の同じ行へ写す。写したら True"""
    with open(old_path, encoding="utf-8") as f:
        m = re.search(r"^" + re.escape(ZIP_LINE_HEAD) + r".*$", f.read(), re.M)
    if not m or "まだ無い" in m.group(0):
        return False
    with open(new_path, encoding="utf-8") as f:
        text = f.read()
    text = re.sub(r"^" + re.escape(ZIP_LINE_HEAD) + r".*$", lambda _: m.group(0), text, count=1, flags=re.M)
    with open(new_path, "w", encoding="utf-8") as f:
        f.write(text)
    return True


def main(argv):
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("render")
    r.add_argument("--run", required=True)
    r.add_argument("--pr")
    r.add_argument("--commit")
    r.add_argument("--branch")
    r.add_argument("--head-sha")
    r.add_argument("--changes")
    r.add_argument("--date", required=True)
    z = sub.add_parser("set-zip")
    z.add_argument("file")
    z.add_argument("--sd-req", required=True)
    c = sub.add_parser("copy-zip-line")
    c.add_argument("old")
    c.add_argument("new")
    a = p.parse_args(argv[1:])
    if a.cmd == "render":
        sys.stdout.write(render(a))
    elif a.cmd == "copy-zip-line":
        return 0 if copy_zip_line(a.old, a.new) else 3
    else:
        set_zip(a.file, a.sd_req)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
