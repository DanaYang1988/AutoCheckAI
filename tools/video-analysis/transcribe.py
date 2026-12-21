# -*- coding: utf-8 -*-
"""演示视频音频转写（whisper base，中文）。

用法：
  venv\\Scripts\\python tools/video-analysis/transcribe.py [起始序号]
首次运行会下载 whisper 模型（~140MB）。
"""
import glob
import os
import subprocess
import sys
import tempfile

import imageio_ffmpeg

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

FFMPEG = imageio_ffmpeg.get_ffmpeg_exe()
VIDEO_DIR = r"C:/Users/Yang Zhen/Desktop/测试/视频"

# whisper 内部调用裸 "ffmpeg"——把 imageio-ffmpeg 目录放进 PATH
os.environ["PATH"] += os.pathsep + os.path.dirname(FFMPEG)


def extract_audio(video_path: str) -> str | None:
    wav = tempfile.mktemp(suffix=".wav")
    r = subprocess.run(
        [FFMPEG, "-y", "-i", video_path, "-ar", "16000", "-ac", "1", wav],
        capture_output=True,
    )
    if r.returncode != 0 or not os.path.exists(wav):
        # 无音频轨的视频（silent）→ 跳过
        try:
            os.remove(wav)
        except OSError:
            pass
        return None
    return wav


def main():
    import whisper

    start = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    model = whisper.load_model("base")
    videos = sorted(glob.glob(VIDEO_DIR + "/*.mp4"))
    for i, video in enumerate(videos):
        if i < start:
            continue
        name = os.path.basename(video)
        wav = extract_audio(video)
        if wav is None:
            print(f"===== [{i}] {name} =====")
            print("(无音频轨)")
            print()
            continue
        try:
            result = model.transcribe(
                wav,
                language="zh",
                initial_prompt="工业视觉检测,漏装,错装,扫描,零件,3D测量,相机",
                fp16=False,
            )
            text = result["text"].strip()
        finally:
            try:
                os.remove(wav)
            except OSError:
                pass
        print(f"===== [{i}] {name} =====")
        print(text if text else "(无语音内容)")
        print()


if __name__ == "__main__":
    main()
