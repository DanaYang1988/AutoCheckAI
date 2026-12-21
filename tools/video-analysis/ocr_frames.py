# -*- coding: utf-8 -*-
"""演示视频帧 OCR 分析工具（Windows 内置 OCR，支持中文）。

用法：
  venv\\Scripts\\python tools/video-analysis/ocr_frames.py <帧目录>
依赖：winrt-runtime + winrt-Windows.Media.Ocr 等（pip install）
"""
import asyncio
import glob
import os
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

from winrt.windows.globalization import Language
from winrt.windows.graphics.imaging import BitmapDecoder
from winrt.windows.media.ocr import OcrEngine
from winrt.windows.storage import StorageFile


async def ocr_file(engine, path):
    file = await StorageFile.get_file_from_path_async(os.path.abspath(path))
    stream = await file.open_async(0)  # FileAccessMode.Read
    decoder = await BitmapDecoder.create_async(stream)
    bitmap = await decoder.get_software_bitmap_async()
    result = await engine.recognize_async(bitmap)
    lines = [line.text for line in result.lines]
    stream.close()
    return lines


async def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else r"C:/Users/Yang Zhen/AppData/Local/Temp/vidframes"
    engine = OcrEngine.try_create_from_language(Language("zh-Hans-CN")) or OcrEngine.try_create_from_user_profile_languages()
    if engine is None:
        print("无可用 OCR 引擎")
        return
    files = sorted(glob.glob(folder + "/*.jpg"))
    print(f"共 {len(files)} 帧")
    for f in files:
        try:
            lines = await ocr_file(engine, f)
            text = " | ".join(lines)
            print(f"[{os.path.basename(f)}] {text[:200]}")
        except Exception as e:
            print(f"[{os.path.basename(f)}] OCR 失败: {e}")


asyncio.run(main())
