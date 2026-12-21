# -*- coding: utf-8 -*-
"""协议第 6 条测试码图生成（可复现资产）。

生成二维码/条形码测试图，用于真机扫码验证（打印或另一屏显示后扫描）：
- 二维码：零件号 111/222/333（PILOT 试点）+ JSON 格式 {"model":"PILOT","part_id":"111"}
- 条形码：Code128（工业常用）+ EAN13（商品码）

用法：
  venv\\Scripts\\python tools/test-codes/make_test_codes.py [输出目录]
默认输出目录：桌面\\检测\\扫码测试图
依赖：qrcode + python-barcode（pip install qrcode python-barcode）
"""
import os
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")


def main():
    import qrcode
    from barcode import Code128, EAN13
    from barcode.writer import ImageWriter

    out = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(r"~/Desktop/检测/扫码测试图")
    os.makedirs(out, exist_ok=True)

    # 协议第 6 条：二维码内容 = 零件号 或 JSON{model,part_id}
    qr_contents = {
        "QR-零件111": "111",
        "QR-零件222": "222",
        "QR-零件333": "333",
        "QR-JSON格式": '{"model":"PILOT","part_id":"111"}',
    }
    for name, content in qr_contents.items():
        qrcode.make(content, box_size=12, border=4).save(os.path.join(out, name + ".png"))

    Code128("AUTO-111-0001", writer=ImageWriter()).save(os.path.join(out, "条码-Code128"))
    EAN13("6901234567892", writer=ImageWriter()).save(os.path.join(out, "条码-EAN13"))

    print("生成完成 →", out)
    for f in sorted(os.listdir(out)):
        print(" ", f)


if __name__ == "__main__":
    main()
