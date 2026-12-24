# -*- coding: utf-8 -*-
"""离线评估 v2：改进版分割 + 特征检测（与 Swift 待移植算法同构）。

v2 改进点：
1. 分割选择不再"只取最大连通域"——对 bg-model/adaptive/otsu 三条路径各取
   前 3 大分量，按（中心接近度 × 尺寸合理性 − 触边惩罚）打分选最优分量
   （修 27 张照片零件占比 4.5%~89% 乱跳）
2. 特征检测：
   - 对比度门槛 40 → 20（深色零件+深色孔的真实孔此前被滤掉）
   - 最小面积 4 → 2（128×128 下 5mm 小孔只有 ~2px）
   - 螺柱粘连：长宽比 > 1.8 即沿长轴按比例拆分（此前 2.5 只拆一次，
     两个并排螺柱组成宽 blob 拆不开）
3. 输出每张照片的：分割路径/零件占比/特征数与位置，供对照 v1
"""
import glob
import os
import sys
from collections import deque

import numpy as np
from PIL import Image

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

IMAGES = r"C:/Users/Yang Zhen/autocheck-training/datasets/images"
EXTRA = r"C:/Users/Yang Zhen/Desktop/测试/样张照片"
CANVAS = 128


def luminance_grid(img: Image.Image) -> np.ndarray:
    gray = img.convert("L").resize((CANVAS, CANVAS), Image.LANCZOS)
    return np.asarray(gray, dtype=np.float32)


def components(mask: np.ndarray, max_n=8) -> list:
    """返回所有连通域（按面积降序，最多 max_n 个），每个为 set of (y,x)。"""
    h, w = mask.shape
    visited = np.zeros((h, w), dtype=bool)
    comps = []
    for sy in range(h):
        for sx in range(w):
            if not mask[sy, sx] or visited[sy, sx]:
                continue
            comp = set()
            q = deque([(sy, sx)])
            visited[sy, sx] = True
            while q:
                y, x = q.popleft()
                comp.add((y, x))
                for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    ny, nx = y + dy, x + dx
                    if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not visited[ny, nx]:
                        visited[ny, nx] = True
                        q.append((ny, nx))
            comps.append(comp)
    comps.sort(key=len, reverse=True)
    return comps[:max_n]


def comp_bbox(comp: set):
    ys = [p[0] for p in comp]
    xs = [p[1] for p in comp]
    return min(ys), min(xs), max(ys), max(xs)


def touches_border(comp: set):
    return any(p[0] <= 0 or p[0] >= CANVAS - 1 or p[1] <= 0 or p[1] >= CANVAS - 1 for p in comp)


def score_component(comp: set, g: np.ndarray, bg_mean: float):
    """零件分量打分：尺寸 × 中心接近 − 触边惩罚。

    - 尺寸：面积 ≥10% 画布即满分（特写零件与中景零件同等对待）；
      背景团块往往过大或过小，尺寸项不惩罚大件——惩罚交给触边与中心
    - 中心接近：拍摄对准零件，背景团块通常偏向一侧
    - 触边惩罚：小分量触边多半是干扰物（重罚），大分量触边是特写零件（轻罚）
    （bg_mean 保留参数位——对照实验确认背景分离度项在真实照片上会把
      覆盖大半画面的背景团块抬回最高分，已移除）
    """
    area = len(comp)
    total = CANVAS * CANVAS
    if area < total * 0.005:   # 太小 = 噪点
        return -1e9
    if area > total * 0.92:    # 太大 = 全图背景/纯色图
        return -1e9
    minY, minX, maxY, maxX = comp_bbox(comp)
    cx = (minX + maxX) / 2 / CANVAS
    cy = (minY + maxY) / 2 / CANVAS
    center_dist = np.hypot(cx - 0.5, cy - 0.5)
    ratio = area / total
    # 尺寸高斯（峰值 25%）：背景团块往往过大/过小，真实零件多为中景比例
    size_score = np.exp(-((ratio - 0.25) ** 2) / (2 * 0.10 ** 2))
    border_penalty = 0.0
    if touches_border(comp):
        border_penalty = 0.15 if ratio > 0.45 else 0.5
    return size_score * (1.0 - center_dist) - border_penalty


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


def adaptive_dark(g: np.ndarray) -> np.ndarray:
    integral = np.zeros((CANVAS + 1, CANVAS + 1))
    for y in range(CANVAS):
        integral[y + 1, 1:] = integral[y, 1:] + np.cumsum(g[y])
    otsu_t = float(otsu(g))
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
            dark[y, x] = (v <= otsu_t) if abs(v - mean) < 3 else (v < mean)
    return dark


def otsu(g: np.ndarray) -> float:
    hist = np.bincount(np.clip(g.astype(int), 0, 255).ravel(), minlength=256)
    total = g.size
    sum_all = np.dot(np.arange(256), hist)
    sum_b = 0.0
    w_b = 0
    max_var = -1.0
    thr = 128
    for t in range(256):
        w_b += hist[t]
        if w_b == 0:
            continue
        w_f = total - w_b
        if w_f == 0:
            break
        sum_b += t * hist[t]
        m_b = sum_b / w_b
        m_f = (sum_all - sum_b) / w_f
        var = w_b * w_f * (m_b - m_f) ** 2
        if var > max_var:
            max_var = var
            thr = t
    return float(thr)


def object_component_v2(g: np.ndarray):
    """多候选打分选择：三路径 × (暗类/亮类) × 前 3 大分量 → 最优。"""
    # 背景环均值（打分基准；与 Swift backgroundModelMask 一致：灰条跳过）
    ring = [g[y, x] for y in range(CANVAS) for x in range(CANVAS)
            if x < 2 or x >= CANVAS - 2 or y < 2 or y >= CANVAS - 2
            if abs(g[y, x] - 114) >= 8]
    bg_mean = float(np.mean(ring)) if ring else None

    candidates = []  # (score, comp, method)
    otsu_t = otsu(g)

    # 路径 1：背景颜色模型
    bg = background_model(g)
    if bg.any():
        for comp in components(~bg):
            candidates.append((score_component(comp, g, bg_mean), comp, "bg-model"))
    # 路径 2：自适应
    ad = adaptive_dark(g)
    for dark_mask in (ad, ~ad):
        for comp in components(dark_mask):
            candidates.append((score_component(comp, g, bg_mean), comp, "adaptive"))
    # 路径 3：Otsu
    od = g <= otsu_t
    for mask in (od, ~od):
        for comp in components(mask):
            candidates.append((score_component(comp, g, bg_mean), comp, "otsu"))

    if not candidates:
        return set(), "none"
    candidates.sort(key=lambda t: -t[0])
    sc, comp, method = candidates[0]
    if sc <= -1e8:
        return set(), "none"
    return comp, method


def detect_features_v2(g: np.ndarray, comp: set, min_area=2, contrast=None):
    """v2 特征检测：自适应对比度门槛、最小面积 2、螺柱递归对半拆分。

    contrast=None → 自适应：floor = max(18, 0.30×|零件均值−背景均值|)；
    面积 < 8 的微小特征要求对比度 ≥ max(floor, 0.5×分离度)——
    真实小孔对比度高（背景透过），纹理噪点对比低被滤掉。
    """
    h = w = CANVAS
    bg_mask = np.zeros((h, w), dtype=bool)
    for y in range(h):
        for x in range(w):
            bg_mask[y, x] = (y, x) not in comp
    ys = [p[0] for p in comp]
    xs = [p[1] for p in comp]
    minPy, minPx, maxPy, maxPx = min(ys), min(xs), max(ys), max(xs)
    part_mean = float(np.mean([g[p] for p in comp]))
    part_area = len(comp)
    margin = max(1, (maxPx - minPx) // 40)

    # 背景环均值（用于孔/螺柱分类 + 自适应对比度）
    ring = [g[y, x] for y in range(h) for x in range(w)
            if x < 2 or x >= w - 2 or y < 2 or y >= h - 2]
    bg_mean = float(np.mean(ring)) if ring else 0.0
    gap = abs(part_mean - bg_mean)
    # 真机"零件上没有孔不要硬标"：被包围的异色斑 ≠ 孔——
    # 通孔必须露出背景色（|特征均值−背景均值| < 30），且对比度达到
    # 零件背景分离度的 60%（真孔几乎全露出背景，纹理斑只偏一半）；
    # 非背景色斑只有强凸起（对比>60 且面积≥8）才按螺柱标注。
    # 真孔太小被滤？模板编辑里把每零件 minHoleArea 调小重新识别即可
    # （宁可漏标，不可硬标——用户可手动补，误标只能手动删）
    hole_contrast = max(20.0, 0.60 * gap)
    max_area = max(part_area * 5 // 100, min_area * 4)  # 特征面积上限 = 零件 5%

    features = []  # (area, mean, kind, cells, bbox)
    visited = np.zeros((h, w), dtype=bool)
    for sy in range(minPy + margin, maxPy - margin + 1):
        for sx in range(minPx + margin, maxPx - margin + 1):
            if not bg_mask[sy, sx] or visited[sy, sx]:
                continue
            cells = []
            q = deque([(sy, sx)])
            visited[sy, sx] = True
            touches = False
            minY, minX, maxY, maxX = h, w, 0, 0
            while q:
                y, x = q.popleft()
                cells.append((y, x))
                minY, minX, maxY, maxX = min(minY, y), min(minX, x), max(maxY, y), max(maxX, x)
                if x <= 1 or x >= w - 2 or y <= 1 or y >= h - 2:
                    touches = True
                for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    ny, nx = y + dy, x + dx
                    if 0 <= ny < h and 0 <= nx < w and bg_mask[ny, nx] and not visited[ny, nx]:
                        visited[ny, nx] = True
                        q.append((ny, nx))
            if touches or len(cells) < min_area or len(cells) >= max_area:
                continue
            feat_mean = float(np.mean([g[c] for c in cells]))
            is_bg_colored = abs(feat_mean - bg_mean) < 30
            if is_bg_colored:
                # 通孔候选：颜色≈背景，对比度≥零件背景分离度的 40%
                if abs(feat_mean - part_mean) < hole_contrast:
                    continue
                kind = "hole"
            else:
                # 非背景色被包围斑：只有强凸起（对比>60 且面积≥8）按螺柱
                if abs(feat_mean - part_mean) <= 60 or len(cells) < 8:
                    continue
                kind = "stud"
            features.append((len(cells), feat_mean, kind, cells, minY, minX, maxY, maxX))

    # 螺柱粘连递归对半拆分（最长 2 层）：长宽比 > 1.8 沿长轴对半，
    # 半块仍细长则再拆——两个/三个并排螺柱都能分开
    def split_stud(cells, depth):
        if depth > 2:
            return [(len(cells), cells)]
        xs = [c[1] for c in cells]
        ys = [c[0] for c in cells]
        minX, maxX = min(xs), max(xs)
        minY, maxY = min(ys), max(ys)
        fw, fh = maxX - minX + 1, maxY - minY + 1
        aspect = max(fw, fh) / max(min(fw, fh), 1)
        if aspect <= 1.8 or len(cells) < min_area * 3:
            return [(len(cells), cells)]
        if fw >= fh:
            mid = (minX + maxX + 1) // 2
            a = [c for c in cells if c[1] < mid]
            b = [c for c in cells if c[1] >= mid]
        else:
            mid = (minY + maxY + 1) // 2
            a = [c for c in cells if c[0] < mid]
            b = [c for c in cells if c[0] >= mid]
        if not a or not b:
            return [(len(cells), cells)]
        return split_stud(a, depth + 1) + split_stud(b, depth + 1)

    out = []
    for area, feat_mean, kind, cells, minY, minX, maxY, maxX in features:
        if kind == "stud":
            for a, ps in split_stud(cells, 0):
                if a >= min_area:
                    out.append((a, feat_mean, kind, ps))
        else:
            out.append((area, feat_mean, kind, cells))
    return out


def main():
    files = sorted(glob.glob(IMAGES + "/*.jpg")) + sorted(glob.glob(EXTRA + "/new-*.jpg"))
    print(f"共 {len(files)} 张照片（27 训练 + {len(files)-27} 新截图照片）\n")
    print(f"{'文件':28s} {'分割':12s} {'占比':>6s} {'特征':>4s}  详情")
    for f in files:
        name = os.path.basename(f)
        try:
            img = Image.open(f)
        except Exception:
            continue
        g = luminance_grid(img)
        comp, method = object_component_v2(g)
        ratio = len(comp) / (CANVAS * CANVAS)
        feats = detect_features_v2(g, comp)
        detail = ", ".join(f"{a}p/{m:.0f}/{k}" for a, m, k, _ in feats[:6])
        print(f"{name:28s} {method:12s} {ratio*100:5.1f}% {len(feats):4d}  [{detail}]")


if __name__ == "__main__":
    main()
