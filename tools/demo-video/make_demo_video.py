# -*- coding: utf-8 -*-
"""AutoCheck AI App 内置演示视频生成脚本（可复现资产）。

输出：App/Sources/Resources/Videos/demo-video.mp4（720×1280，30fps，H.264）。
画面与 App 实际 UI 同主题（深蓝工业风 AppTheme），全程带橙色"演示"标识，
片尾如实声明检测结果为演示脚本生成——诚实性原则同样适用于宣传素材。

依赖：PIL + imageio-ffmpeg（提供含 libx264 的 ffmpeg 静态二进制）。
用法：
  venv\\Scripts\\python tools/demo-video/make_demo_video.py
"""
import math
import os
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFont

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

W, H = 720, 1280
FPS = 30

# AppTheme 色板（与 App/Sources/Infrastructure/Theme/AppTheme.swift 一致）
PRIMARY = (22, 70, 110)        # #16466E
PRIMARY_DARK = (14, 46, 77)    # #0E2E4D
PRIMARY_LIGHT = (232, 241, 248)  # #E8F1F8
OK = (30, 142, 61)             # #1E8E3D
NG = (217, 41, 37)             # #D92925
REVIEW = (249, 171, 0)         # #F9AB00
DEMO = (255, 149, 0)           # 橙色演示标识
CARD_BORDER = (224, 229, 236)
WHITE = (255, 255, 255)
BLACK = (10, 18, 26)
GRAY = (120, 130, 142)

FONT_BOLD = "C:/Windows/Fonts/msyhbd.ttc"
FONT_REG = "C:/Windows/Fonts/msyh.ttc"
_cache = {}


def font(size, bold=False):
    key = (size, bold)
    if key not in _cache:
        _cache[key] = ImageFont.truetype(FONT_BOLD if bold else FONT_REG, size)
    return _cache[key]


def rounded(draw, box, radius, fill=None, outline=None, width=1):
    draw.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def text_center(draw, xy, text, size, fill=WHITE, bold=False):
    f = font(size, bold)
    draw.text(xy, text, font=f, fill=fill, anchor="mm")


def text_left(draw, xy, text, size, fill=BLACK, bold=False):
    draw.text(xy, text, font=font(size, bold), fill=fill, anchor="lm")


def status_badge(draw, xy, text, color):
    w, h = 148, 44
    rounded(draw, (xy[0] - w / 2, xy[1] - h / 2, xy[0] + w / 2, xy[1] + h / 2), 22, fill=color)
    text_center(draw, xy, text, 24, WHITE, bold=True)


def card(draw, box, title, subtitle="", title_size=26, fill=PRIMARY_LIGHT):
    rounded(draw, box, 16, fill=fill, outline=CARD_BORDER, width=2)
    if title:
        text_left(draw, (box[0] + 24, box[1] + 34), title, title_size, PRIMARY_DARK, bold=True)
    if subtitle:
        text_left(draw, (box[0] + 24, box[1] + 72), subtitle, 20, GRAY)


def nav_bar(draw, title):
    draw.rectangle((0, 0, W, 110), fill=PRIMARY)
    text_center(draw, (W / 2, 62), title, 34, WHITE, bold=True)


def demo_banner(draw, alpha=1.0):
    """橙色演示横幅——App 内演示模式同款语义"""
    rounded(draw, (24, 128, W - 24, 172), 12, fill=DEMO)
    text_center(draw, (W / 2, 150), "演示模式 DEMO · 检测结果为演示脚本生成", 24, WHITE, bold=True)


def tab_bar(draw):
    draw.rectangle((0, H - 96, W, H), fill=WHITE, outline=CARD_BORDER, width=2)
    labels = [("工作台", True), ("历史", False), ("扫码", False), ("设置", False)]
    x = W / 8
    for name, active in labels:
        text_center(draw, (x, H - 48), name, 22, PRIMARY if active else GRAY, bold=active)
        x += W / 4


# ---------------------------------------------------------------- 分镜渲染
# 每个 render(draw, t) 收到局部进度 t∈[0,1]；返回后由主循环合成转场


def scene_intro(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_DARK)
    # 顶部装饰弧线
    draw.ellipse((W - 420, -260, W + 220, 380), fill=PRIMARY)
    # 缩放入场
    scale = 0.85 + 0.15 * min(t * 2.5, 1)
    s = int(300 * scale)
    cx, cy = W / 2, 380
    rounded(draw, (cx - s / 2, cy - s / 2, cx + s / 2, cy + s / 2), 48, fill=PRIMARY)
    text_center(draw, (cx, cy), "AutoCheck", 64, WHITE, bold=True)
    text_center(draw, (W / 2, 520), "装配质量智能检测", 44, WHITE, bold=True)
    text_center(draw, (W / 2, 590), "漏装 · 错装 · 多装 · 相似件 · 位置 · 方向", 26, PRIMARY_LIGHT)
    if t > 0.35:
        status_badge(draw, (W / 2, 700), "演示视频 DEMO", DEMO)
    text_center(draw, (W / 2, 820), "功能演示 · 规则引擎真实实现", 26, PRIMARY_LIGHT)
    text_center(draw, (W / 2, H - 130), "AutoCheck AI  v0.4.1", 24, GRAY)


def scene_login(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_DARK)
    rounded(draw, (60, 200, W - 60, 780), 20, fill=WHITE)
    text_center(draw, (W / 2, 280), "AutoCheck AI", 40, PRIMARY, bold=True)
    text_center(draw, (W / 2, 330), "登录 Login", 24, GRAY)
    rounded(draw, (110, 420, W - 110, 492), 12, outline=CARD_BORDER, width=2)
    text_left(draw, (134, 456), "操作员号 Operator ID", 24, GRAY)
    rounded(draw, (110, 540, W - 110, 612), 12, outline=CARD_BORDER, width=2)
    text_left(draw, (134, 576), "角色 Role · 检验员 Inspector", 24, PRIMARY_DARK)
    rounded(draw, (110, 680, W - 110, 748), 14, fill=PRIMARY)
    text_center(draw, (W / 2, 714), "登  录", 28, WHITE, bold=True)
    text_center(draw, (W / 2, 900), "观看演示视频 ↓", 24, DEMO, bold=True)
    text_center(draw, (W / 2, H - 60), "App 版本 0.4.1", 20, GRAY)


def scene_home(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_LIGHT)
    nav_bar(draw, "工作台 Dashboard")
    text_left(draw, (40, 160), "装配质量检测", 38, PRIMARY_DARK, bold=True)
    text_left(draw, (40, 206), "选择车型分组开始检测", 24, GRAY)
    # 车型分组两卡片
    for i, (name, sub) in enumerate([("白车身 Body-in-White", "焊装车间 · 6 车型"), ("总装 Final Assembly", "总装线 · 3 车型")]):
        y = 250 + i * 130
        rounded(draw, (40, y, W - 40, y + 108), 16, fill=WHITE, outline=CARD_BORDER, width=2)
        rounded(draw, (56, y + 22, 108, y + 86), 12, fill=PRIMARY_LIGHT)
        text_center(draw, (82, y + 54), str(i + 1), 34, PRIMARY, bold=True)
        text_left(draw, (128, y + 40), name, 26, PRIMARY_DARK, bold=True)
        text_left(draw, (128, y + 76), sub, 20, GRAY)
    # 四入口
    entries = [("开始检测", "Start"), ("车型管理", "Models"), ("零件库", "Parts"), ("检测记录", "Records")]
    for i, (name, en) in enumerate(entries):
        x = 40 + (i % 2) * 330
        y = 540 + (i // 2) * 190
        card(draw, (x, y, x + 310, y + 165), name, en)
    tab_bar(draw)


def scene_vehicle(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_LIGHT)
    nav_bar(draw, "车型选择 Vehicle")
    groups = [("白车身", ["BJ7", "T7", "T15"]), ("总装", ["PILOT", "T15-铝型"])]
    y = 170
    for gname, codes in groups:
        text_left(draw, (40, y), gname, 26, GRAY, bold=True)
        y += 52
        for code in codes:
            hot = (code == "PILOT")
            rounded(draw, (40, y, W - 40, y + 84), 14, fill=WHITE if not hot else PRIMARY, outline=PRIMARY if hot else CARD_BORDER, width=2)
            text_left(draw, (64, y + 42), code, 28, WHITE if hot else PRIMARY_DARK, bold=True)
            if hot:
                text_center(draw, (W - 120, y + 42), "✓ 已接入真实模型", 20, WHITE)
            y += 104
        y += 20
    text_center(draw, (W / 2, 1000), "PILOT：试点模型（检测 + 相似件细分类）", 24, DEMO, bold=True)
    text_center(draw, (W / 2, 1050), "其余车型：演示模式", 24, GRAY)


def scene_capture(draw, t):
    draw.rectangle((0, 0, W, H), fill=BLACK)
    # 取景画面：灰底 + 中央零件示意（圆角矩形块）
    draw.rectangle((20, 40, W - 20, 980), fill=(45, 52, 60))
    px0, py0, pw, ph = 240, 240, 240, 320
    rounded(draw, (px0, py0, px0 + pw, py0 + ph), 20, fill=(90, 100, 110))
    rounded(draw, (px0 + 20, py0 + 24, px0 + pw - 20, py0 + 70), 8, fill=(120, 130, 140))
    # 引导框脉冲
    pulse = 3 + int(2 * math.sin(t * math.pi * 4))
    draw.rectangle((px0 - pulse, py0 - pulse, px0 + pw + pulse, py0 + ph + pulse),
                   outline=PRIMARY_LIGHT, width=4)
    # 对焦框
    draw.rectangle((W / 2 - 90, 550 - 90, W / 2 + 90, 550 + 90), outline=REVIEW, width=3)
    # 快门（按压动画：0.45-0.6 按下）
    pressed = 0.45 <= t <= 0.6
    cy_ = 1120
    r = 64 if not pressed else 58
    draw.ellipse((W / 2 - r, cy_ - r, W / 2 + r, cy_ + r), outline=WHITE, width=8)
    draw.ellipse((W / 2 - r + 14, cy_ - r + 14, W / 2 + r - 14, cy_ + r - 14), fill=WHITE if pressed else None)
    if t > 0.62:
        text_center(draw, (W / 2, 1030), "拍摄完成 ✓", 26, OK, bold=True)
    else:
        text_center(draw, (W / 2, 1030), "对准零件 · 点击快门", 24, WHITE)
    if pressed:
        # 快门瞬间：画面提亮模拟闪光（RGB 模式无 alpha，用浅灰整体覆盖近似）
        flash = Image.new("RGB", (W, H), (235, 240, 246))
        draw.bitmap((0, 0), flash.convert("1"), fill=(235, 240, 246))


def scene_processing(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_DARK)
    text_center(draw, (W / 2, 480), "AI 检测中…", 44, WHITE, bold=True)
    text_center(draw, (W / 2, 540), "质量门 → 识别 → 规则引擎", 26, PRIMARY_LIGHT)
    rounded(draw, (140, 620, W - 140, 648), 14, fill=(255, 255, 255, 0), outline=WHITE, width=2)
    w = int((W - 280) * min(t * 3, 1))
    rounded(draw, (140, 620, 140 + w, 648), 14, fill=REVIEW)
    if t > 0.4:
        text_center(draw, (W / 2, 700), "规则引擎：真实完整实现", 24, OK, bold=True)


def scene_result(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_LIGHT)
    nav_bar(draw, "检测结果 Result")
    demo_banner(draw)
    # 结果图区 + 检测框动画
    img_box = (40, 200, W - 40, 660)
    draw.rectangle(img_box, fill=(45, 52, 60))
    boxes = [(200, 300, 320, 240, OK), (300, 570, 200, 150, OK)]
    for i, (bx, by, bw, bh, color) in enumerate(boxes):
        if t * 5 > i:
            k = min(max((t * 5 - i), 0), 1)
            w_, h_ = bw * (0.7 + 0.3 * k), bh * (0.7 + 0.3 * k)
            draw.rectangle((bx - w_ / 2, by - h_ / 2, bx + w_ / 2, by + h_ / 2), outline=color, width=4)
            text_left(draw, (bx - w_ / 2 + 8, by - h_ / 2 + 40), "111 · 98%", 22, color, bold=True)
    if t > 0.45:
        status_badge(draw, (W / 2, 760), "通过 OK", OK)
    # 明细表
    y = 830
    rows = [("111 左铰链", "1/1", "OK"), ("222 右铰链", "1/1", "OK"), ("333 锁扣", "1/1", "OK")]
    for i, (name, count, verdict) in enumerate(rows):
        if t * 4 > i:
            k = min(max((t * 4 - i), 0), 1)
            row_box = (40, y, W - 40, y + 92)
            rounded(draw, row_box, 14, fill=WHITE, outline=CARD_BORDER, width=2)
            text_left(draw, (64, y + 46), name, 24, PRIMARY_DARK, bold=True)
            text_center(draw, (W - 200, y + 46), count, 24, GRAY)
            c = OK if verdict == "OK" else NG
            text_center(draw, (W - 90, y + 46), verdict, 24, c, bold=True)
        y += 108
    text_center(draw, (W / 2, H - 140), "橙色横幅：演示结果绝不与真实检测混淆", 20, GRAY)


def scene_qr(draw, t):
    draw.rectangle((0, 0, W, H), fill=BLACK)
    draw.rectangle((20, 40, W - 20, H - 40), fill=(45, 52, 60))
    # 取景框
    frame = 300
    fx, fy = W / 2 - frame / 2, 360
    draw.rectangle((fx, fy, fx + frame, fy + frame), outline=WHITE, width=3)
    # 二维码
    qx, qy = fx + 40, fy + 40
    qs = frame - 80
    draw.rectangle((qx, qy, qx + qs, qy + qs), fill=WHITE)
    for i in range(6):
        for j in range(6):
            if (i * 7 + j * 3) % 5 < 3:
                cw = qs / 6
                draw.rectangle((qx + i * cw, qy + j * cw, qx + (i + 1) * cw, qy + (j + 1) * cw), fill=BLACK)
    # 扫描线
    ly = fy + 20 + (frame - 40) * (t % 1.0)
    draw.rectangle((fx + 12, ly, fx + frame - 12, ly + 6), fill=REVIEW)
    # 条形码
    by = fy + frame + 120
    draw.rectangle((120, by, W - 120, by + 150), fill=WHITE)
    x = 130
    widths = [3, 1, 2, 4, 1, 3, 1, 2, 3, 1, 4, 2, 1, 3, 2, 4, 1, 1, 3, 2]
    for wdt in widths * 4:
        if x >= W - 130:
            break
        draw.rectangle((x, by + 12, x + wdt * 4, by + 138), fill=BLACK)
        x += (wdt + 1) * 4
    text_center(draw, (W / 2, by + 210), "二维码 / 条形码 · 扫码自动进入对应零件检测", 24, WHITE)
    text_center(draw, (W / 2, by + 258), "Code128 · EAN13 · Code39 · QR …", 22, PRIMARY_LIGHT)


def scene_contour(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_LIGHT)
    nav_bar(draw, "轮廓比对 Reference Match")
    # 轮廓画布：随 t 逐步绘制轮廓点（模拟提取过程）
    canvas_box = (40, 160, W - 40, 720)
    rounded(draw, canvas_box, 16, fill=(16, 24, 34))
    pts = [(0.5 + 0.30 * math.cos(a), 0.55 + 0.26 * math.sin(a)) for a in [i / 40 * 2 * math.pi for i in range(40)]]
    n = int(len(pts) * min(t * 3, 1))
    for i in range(max(n - 1, 0)):
        p1, p2 = pts[i], pts[(i + 1) % len(pts)]
        x1, y1 = canvas_box[0] + p1[0] * (W - 80), canvas_box[1] + p1[1] * 560
        x2, y2 = canvas_box[0] + p2[0] * (W - 80), canvas_box[1] + p2[1] * 560
        draw.line((x1, y1, x2, y2), fill=OK, width=4)
    if t > 0.4:
        rounded(draw, (W / 2 - 180, 880, W / 2 + 180, 940), 20, fill=OK)
        text_center(draw, (W / 2, 910), "相似度 96% · OK", 28, WHITE, bold=True)
    text_center(draw, (W / 2, 1000), "零训练真实算法：Hu 不变矩 + Vision 轮廓", 24, GRAY)
    text_center(draw, (W / 2, 1050), "适合样张先行的零件", 24, GRAY)


def scene_models(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_LIGHT)
    nav_bar(draw, "模型自检 Model Self-test")
    rows = [("part-detector", "0.1.0-pilot", True), ("part-classifier", "0.1.0-pilot", True),
            ("part-embedding", "未接入", False), ("hole-detector", "未接入", False)]
    y = 180
    for i, (name, ver, ok_flag) in enumerate(rows):
        if t * 4 > i:
            rounded(draw, (40, y, W - 40, y + 96), 14, fill=WHITE, outline=CARD_BORDER, width=2)
            text_left(draw, (64, y + 30), name, 26, PRIMARY_DARK, bold=True)
            text_left(draw, (64, y + 66), ver, 20, GRAY)
            c = OK if ok_flag else NG
            text_center(draw, (W - 110, y + 48), "✓" if ok_flag else "✗", 34, c, bold=True)
        y += 118
    text_center(draw, (W / 2, 700), "三段耗时：预处理 / 推理 / 后处理分别上报", 24, GRAY)
    text_center(draw, (W / 2, 750), "试点模型仅跑通流程 · 非生产质量", 24, DEMO, bold=True)


def scene_history(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_LIGHT)
    nav_bar(draw, "检测记录 History")
    y = 170
    for i, (time, verdict, has_demo) in enumerate([("12-19 14:32", "OK", True), ("12-19 11:05", "复核", True)]):
        if t * 3 > i:
            rounded(draw, (40, y, W - 40, y + 130), 16, fill=WHITE, outline=CARD_BORDER, width=2)
            text_left(draw, (64, y + 30), f"PILOT · {time}", 24, PRIMARY_DARK, bold=True)
            vc = OK if verdict == "OK" else REVIEW
            text_center(draw, (W - 90, y + 30), verdict, 24, vc, bold=True)
            text_left(draw, (64, y + 74), "规则 v1.0.0 · 模型 0.1.0-pilot", 20, GRAY)
            status_badge(draw, (W - 170, y + 100), "演示", DEMO)
        y += 150
    text_center(draw, (W / 2, 560), "每条记录：双版本留痕 + 演示章 + 图片相对路径", 24, GRAY)
    text_center(draw, (W / 2, 610), "历史可追溯，绝不混淆", 24, GRAY)


def scene_outro(draw, t):
    draw.rectangle((0, 0, W, H), fill=PRIMARY_DARK)
    rounded(draw, (60, 260, W - 60, 980), 20, fill=PRIMARY)
    text_center(draw, (W / 2, 380), "本视频为功能演示", 40, WHITE, bold=True)
    lines = [
        "检测结果由演示检测器脚本生成",
        "并非真实模型输出",
        "规则引擎（装配判定）为真实完整实现",
        "PILOT 车型已接入试点模型",
        "（27 张试点图 · 跑通流程 · 非生产质量）",
    ]
    y = 520
    for line in lines:
        text_center(draw, (W / 2, y), line, 28, PRIMARY_LIGHT)
        y += 64
    status_badge(draw, (W / 2, 1000), "演示视频 DEMO", DEMO)
    text_center(draw, (W / 2, 1110), "AutoCheck AI · 版本 0.4.1", 26, GRAY)


SCENES = [
    (scene_intro, 4.0),
    (scene_login, 4.0),
    (scene_home, 5.0),
    (scene_vehicle, 4.0),
    (scene_capture, 6.0),
    (scene_processing, 3.0),
    (scene_result, 6.0),
    (scene_qr, 5.0),
    (scene_contour, 5.0),
    (scene_models, 4.0),
    (scene_history, 4.0),
    (scene_outro, 4.0),
]
FADE = 0.4  # 转场淡入淡出秒数


def render_frame(frame_index):
    """合成第 frame_index 帧（含相邻场景交叉淡化）"""
    t_global = frame_index / FPS
    # 定位当前场景与下一场景
    acc = 0.0
    scene_idx = 0
    for i, (_, dur) in enumerate(SCENES):
        if t_global < acc + dur - FADE:
            scene_idx = i
            break
        acc += dur
    else:
        scene_idx = len(SCENES) - 1
    local_t = min(max(t_global - acc, 0.0) / SCENES[scene_idx][1], 1.0)

    img = Image.new("RGB", (W, H), WHITE)
    draw = ImageDraw.Draw(img)
    SCENES[scene_idx][0](draw, local_t)

    # 交叉淡化：本场景结尾混入下一场景开头
    into_next = t_global - (acc + SCENES[scene_idx][1] - FADE)
    if 0 < into_next < FADE and scene_idx < len(SCENES) - 1:
        alpha = min(intersect := into_next / FADE, 1.0)
        img2 = Image.new("RGB", (W, H), WHITE)
        draw2 = ImageDraw.Draw(img2)
        SCENES[scene_idx + 1][0](draw2, 0.0)
        img = Image.blend(img, img2, alpha)
    return img


def main():
    # 编码用 opencv-python 自带 FFmpeg。首选 avc1（H.264，需外置 OpenH264 DLL）；
    # 无 DLL 时回退 mp4v（MPEG-4 Part 2，iOS AVPlayer 支持播放），两种均为
    # opencv 自带编码器，不引入额外外部依赖。
    import cv2
    import numpy as np

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "App", "Sources", "Resources", "Videos")
    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, "demo-video.mp4")

    total = int(sum(d for _, d in SCENES) * FPS)
    print(f"总时长 {total / FPS:.1f}s · {total} 帧 @ {FPS}fps → {out_path}")

    # avc1 在无 OpenH264 DLL 时 isOpened 假阳性（实际编码失败回退，产物巨大），
    # 统一用 mp4v（opencv 内置 MPEG-4 Part 2 编码器，无外部依赖，iOS 可播放）。
    codec = "mp4v"
    print(f"编码器：{codec}")

    writer = cv2.VideoWriter(out_path, cv2.VideoWriter_fourcc(*codec), FPS, (W, H))
    if not writer.isOpened():
        raise RuntimeError("cv2.VideoWriter 打开失败")
    for i in range(total):
        img = render_frame(i)
        frame = np.array(img)[:, :, ::-1].copy()  # RGB → BGR
        writer.write(frame)
        if i % 300 == 0:
            print(f"  渲染进度 {i}/{total}")
    writer.release()

    # 回读校验：可解码 = 容器/编码有效；并核对文件头 fourcc 防 isOpened 假阳性
    cap = cv2.VideoCapture(out_path)
    ok, _ = cap.read()
    cap.release()
    if not ok:
        raise RuntimeError("回读校验失败：生成的视频无法解码")
    with open(out_path, "rb") as f:
        head = f.read()
    # opencv 写 mp4 时 moov 在文件尾，须全文检索 fourcc（文件仅 10MB 级）
    if b"mp4v" not in head and b"avc1" not in head:
        raise RuntimeError("全文未见 mp4v/avc1 fourcc，编码器回退异常")
    size_mb = os.path.getsize(out_path) / 1024 / 1024
    print(f"完成：{out_path}（{size_mb:.1f} MB，编码 {codec}，回读+fourcc 校验通过）")


if __name__ == "__main__":
    main()
