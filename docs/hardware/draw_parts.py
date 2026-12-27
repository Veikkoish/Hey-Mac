"""Draws docs/hardware/parts.png from the STL files, without changing them."""
from pathlib import Path
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
from matplotlib.collections import PolyCollection

HERE = Path(__file__).parent
PARTS = ["Base-B", "Base-T", "Base-attach", "Arm-left", "Arm-right", "Rot-Disc", "bolt", "nut",
         "Disp-attach", "Disp-back", "Disp-front", "Disp-ring"]

def load(name):
    raw = np.fromfile(HERE.parents[1] / "hardware/Exports" / f"{name}.stl", dtype=np.uint8)[84:]
    return raw.reshape(-1, 50)[:, 12:48].copy().view("<f4").reshape(-1, 3, 3)

def turn(degrees, tilt):
    a, b = np.radians([degrees, tilt])
    z = np.array([[np.cos(a), -np.sin(a), 0], [np.sin(a), np.cos(a), 0], [0, 0, 1]])
    x = np.array([[1, 0, 0], [0, np.cos(b), -np.sin(b)], [0, np.sin(b), np.cos(b)]])
    return x @ z

figure, axes = plt.subplots(3, 5, figsize=(15, 9), dpi=110)
for axis in axes.flat: axis.axis("off")
for axis, name in zip(axes.flat, PARTS):
    shape = load(name)
    size = np.ptp(shape.reshape(-1, 3), axis=0)
    seen = shape @ turn(35, 25).T  # x right, y away, z up
    normal = np.cross(seen[:, 1] - seen[:, 0], seen[:, 2] - seen[:, 0])
    length = np.linalg.norm(normal, axis=1).astype(float)
    front = (normal[:, 1] < 0) & (length > 0)
    seen, normal = seen[front], normal[front] / length[front, None]
    order = np.argsort(-seen[:, :, 1].mean(axis=1))
    light = np.clip(normal @ np.array([-0.4, -0.7, 0.6]), 0, 1)[order]
    shade = 0.35 + 0.6 * light
    axis.add_collection(PolyCollection(seen[order][:, :, [0, 2]], facecolors=np.stack([shade] * 3, 1), edgecolors="face", linewidths=0.2))
    axis.set_aspect("equal"); axis.autoscale_view()
    axis.set_title(f"{name}\n" + " × ".join(f"{v:.0f}" for v in size) + " mm", fontsize=13)
figure.tight_layout()
figure.savefig(HERE / "parts.png")
