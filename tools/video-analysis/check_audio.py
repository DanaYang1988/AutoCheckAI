# -*- coding: utf-8 -*-
"""检查演示视频是否含音频轨（供转写判断）。"""
import glob
import subprocess
import sys

import imageio_ffmpeg

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

exe = imageio_ffmpeg.get_ffmpeg_exe()
videos = sorted(glob.glob(r"C:/Users/Yang Zhen/Desktop/测试/视频/*.mp4"))
for v in videos:
    r = subprocess.run([exe, "-i", v], capture_output=True, text=True)
    has_audio = "Audio:" in r.stderr
    print(("AUDIO " if has_audio else "silent"), v.rsplit("\\", 1)[-1])
