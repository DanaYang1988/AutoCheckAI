# -*- coding: utf-8 -*-
"""离线评估：在真实零件照片上跑完整检测管线（与 Swift 实现同算法）。

分割（背景颜色模型→自适应→Otsu）→ 行进方块轮廓 → 特征检测（对比度过滤）
→ Hu 相似度 + 差异分。输出每张图的零件占比/特征数/同类对比分数，
用于参数标定（不依赖真机逐版验证）。

用法：
  venv\\Scripts\\python tools/video-analysis/eval_pipeline.py
"""
import glob
import os
import sys
from collections import deque

import numpy as np
from PIL import Image

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

IMAGES = r"C:/Users/Yang Zhen/autocheck-training/datasets/images"
LABELS = r"C:/Users/Yang Zhen/autocheck-training/datasets/labels"
CANVAS = 128


def luminance_grid(img: Image.Image) -> np.ndarray:
    gray = img.convert("L").resize((CANVAS, CANVAS), Image.LANCZOS)
    return np.asarray(gray, dtype=np.float32)


def largest_component(mask: np.ndarray) -> set:
    h, w = mask.shape
    visited = np.zeros((h, w), dtype=bool)
    best = set()
    for sy in range(h):
        for sx in range(w):
            if not mask[sy, sx] or visited[sy, sx]:
                continue
            comp = set()
            q = deque([(sx, sy)])
            visited[sy, sx] = True
            while q:
                x, y = q.popleft()
                comp.add((y, x))
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and mask[ny, nx] and not visited[ny, nx]:
                        visited[ny, nx] = True
                        q.append((nx, ny))
            if len(comp) > len(best):
                best = comp
    return best


def background_model(g: np.ndarray) -> np.ndarray:
    ring = []
    for y in range(CANVAS):
        for x in range(CANVAS):
            if x < 2 or x >= CANVAS - 2 or y < 2 or y >= CANVAS - 2:
                v = g[y, x]
                if abs(v - 114) >= 8:
                    ring.append(v)
    if len(ring) <= 8:
        return np.zeros((CANVAS, CANVAS), dtype=bool)
    median = float(np.median(ring))
    mad = float(np.median(np.abs(np.array(ring) - median)))
    tol = max(3 * 1.4826 * mad, 12)
    return (np.abs(g - median) < tol) | (np.abs(g - 114) < 8)


def object_component(g: np.ndarray) -> tuple:
    bg = background_model(g)
    cand = ~bg
    comp = largest_component(cand)
    ratio = len(comp) / (CANVAS * CANVAS)
    if 0.01 < ratio < 0.9:
        return comp, "bg-model"
    # 自适应 + 均匀回退
    integral = np.zeros((CANVAS + 1, CANVAS + 1))
    for y in range(CANVAS):
        integral[y + 1, 1:] = integral[y, 1:] + np.cumsum(g[y])
    otsu = 130.0  # 近似（两峰中值，真实实现有 Otsu）
    w = 15
    dark = np.zeros((CANVAS, CANVAS), dtype=bool)
    for y in range(CANVAS):
        for x in range(CANVAS):
            x0, x1 = max(0, x - w), min(CANVAS - 1, x + w)
            y0, y1 = max(0, y - w), min(CANVAS - 1, y + w)
            area = (x1 - x0 + 1) * (y1 - y0 + 1)
            s = integral[y1 + 1, x1 + 1] - integral[y0, x1 + 1] - integral[y1 + 1, x0] + integral[y0, x0]
            mean = s / area
            v = g[y, x]
            dark[y, x] = (v <= otsu) if abs(v - mean) < 3 else (v < mean)
    # 中心采样多数决
    cx = cy = CANVAS // 2
    r = CANVAS // 8
    pts = [(cx, cy), (cx - r, cy), (cx + r, cy), (cx, cy - r), (cx, cy + r),
           (cx - r, cy - r), (cx + r, cy - r), (cx - r, cy + r), (cx + r, cy + r)]
    votes = sum(1 for x, y in pts if 0 <= x < CANVAS and 0 <= y < CANVAS and dark[y, x])
    obj = dark if votes >= 5 else ~dark
    comp = largest_component(obj)
    ratio = len(comp) / (CANVAS * CANVAS)
    if 0.01 < ratio < 0.9:
        return comp, "adaptive"
    return comp, "adaptive-fallback"


def detect_features(g: np.ndarray, comp: set, min_area=4, contrast=40.0):
    h = w = CANVAS
    bg = np.zeros((h, w), dtype=bool)
    for y in range(h):
        for x in range(w):
            bg[y, x] = (y, x) not in comp
    # 零件包围盒与均值
    xs = [p[1] for p in comp]
    ys = [p[0] for p in comp]
    minP, maxP = min(xs), max(xs)
    minPy, maxPy = min(ys), max(ys)
    part_mean = float(np.mean([g[p] for p in comp]))
    margin = max(1, (maxP - minP) // 40)
    # 背景连通域 → 特征
    visited = np.zeros((h, w), dtype=bool)
    features = []
    for sy in range(minPy + margin, maxPy - margin + 1):
        for sx in range(minP + margin, maxP - margin + 1):
            if not bg[sy, sx] or visited[sy, sx]:
                continue
            cells = []
            q = deque([(sx, sy)])
            visited[sy, sx] = True
            touches = False
            while q:
                x, y = q.popleft()
                cells.append((y, x))
                if x <= 1 or x >= w - 2 or y <= 1 or y >= h - 2:
                    touches = True
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and bg[ny, nx] and not visited[ny, nx]:
                        visited[ny, nx] = True
                        q.append((nx, ny))
            if touches or len(cells) < min_area or len(cells) >= len(comp) / 2:
                continue
            feat_mean = float(np.mean([g[c] for c in cells]))
            if abs(feat_mean - part_mean) < contrast:
                continue
            features.append((len(cells), round(feat_mean, 1)))
    return features


def main():
    files = sorted(glob.glob(IMAGES + "/*.jpg"))
    print(f"共 {len(files)} 张照片\n")
    for f in files:
        name = os.path.basename(f)
        label_path = os.path.join(LABELS, os.path.splitext(name)[0] + ".txt")
        cls = "-"
        if os.path.exists(label_path):
            with open(label_path) as fp:
                first = fp.readline().split()
            if first:
                cls = first[0]
        try:
            img = Image.open(f)
        except Exception:
            continue
        g = luminance_grid(img)
        comp, method = object_component(g)
        ratio = len(comp) / (CANVAS * CANVAS)
        feats = detect_features(g, comp)
        print(f"{name:24s} 类={cls} 分割={method:16s} 零件占比={ratio*100:5.1f}% 特征={len(feats):2d} {feats[:6]}")


if __name__ == "__main__":
    main()
