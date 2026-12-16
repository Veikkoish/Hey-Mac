#!/usr/bin/env python3
"""
Unified animation builder for facial expressions.
Generates animations with variable stroke width (tapered effect).
"""

import os
import math
from pathlib import Path
from face_states import *


def ease_in_out(t):
    """Softer sine-based easing function"""
    return -(math.cos(math.pi * t) - 1) / 2


def sample_bezier_path(path_d, num_samples=70):
    """Sample points along a quadratic bezier path"""
    import re
    points = []
    coords = re.findall(r'[-+]?\d*\.?\d+', path_d)
    if len(coords) >= 6:  # M x y Q cx cy x y
        x0, y0 = float(coords[0]), float(coords[1])
        cx, cy = float(coords[2]), float(coords[3])
        x1, y1 = float(coords[4]), float(coords[5])
        
        for i in range(num_samples):
            t = i / (num_samples - 1)
            x = (1-t)**2 * x0 + 2*(1-t)*t * cx + t**2 * x1
            y = (1-t)**2 * y0 + 2*(1-t)*t * cy + t**2 * y1
            points.append((x, y))
    return points


def sample_ellipse_path(cx, cy, rx, ry, num_samples=40, overlap=True):
    """Sample points along an ellipse"""
    points = []
    max_angle = 2 * math.pi
    if overlap:
        max_angle = 2 * math.pi + 0.1  # Small overlap for smooth connection
    
    for i in range(num_samples):
        angle = max_angle * i / (num_samples - 1)
        x = cx + rx * math.cos(angle)
        y = cy + ry * math.sin(angle)
        points.append((x, y))
    return points


def create_tapered_polygon_from_points(points, progress, base_width=35):
    """Create a filled polygon with variable width (thicker in center, thinner at ends)"""
    if len(points) < 2 or progress <= 0:
        return ""
    
    # Calculate how many points to include based on progress
    num_points_to_use = max(2, int(len(points) * progress))
    visible_points = points[:num_points_to_use]
    
    if len(visible_points) < 2:
        return ""
    
    # Create polygon points - for each point, calculate perpendicular offset
    polygon_points = []
    
    for i, (x, y) in enumerate(visible_points):
        # Calculate taper factor: 1.0 at center, 0.3 at ends
        t = i / (len(visible_points) - 1) if len(visible_points) > 1 else 0.5
        taper_factor = 0.3 + 0.7 * (1 - 4 * (t - 0.5) ** 2)  # Parabolic
        width = base_width * taper_factor
        
        # Calculate perpendicular direction
        if i < len(visible_points) - 1:
            dx = visible_points[i+1][0] - x
            dy = visible_points[i+1][1] - y
        else:
            dx = x - visible_points[i-1][0]
            dy = y - visible_points[i-1][1]
        
        # Normalize and get perpendicular
        dist = math.sqrt(dx*dx + dy*dy)
        if dist > 0:
            perp_x = -dy / dist
            perp_y = dx / dist
        else:
            perp_x, perp_y = 0, 1
        
        # Add points on both sides
        offset_x = perp_x * width / 2
        offset_y = perp_y * width / 2
        polygon_points.append((x - offset_x, y - offset_y))
    
    # Add points on the other side (in reverse)
    for i in range(len(visible_points) - 1, -1, -1):
        x, y = visible_points[i]
        t = i / (len(visible_points) - 1) if len(visible_points) > 1 else 0.5
        taper_factor = 0.3 + 0.7 * (1 - 4 * (t - 0.5) ** 2)
        width = base_width * taper_factor
        
        if i > 0:
            dx = x - visible_points[i-1][0]
            dy = y - visible_points[i-1][1]
        else:
            dx = visible_points[i+1][0] - x
            dy = visible_points[i+1][1] - y
        
        dist = math.sqrt(dx*dx + dy*dy)
        if dist > 0:
            perp_x = -dy / dist
            perp_y = dx / dist
        else:
            perp_x, perp_y = 0, 1
        
        offset_x = perp_x * width / 2
        offset_y = perp_y * width / 2
        polygon_points.append((x + offset_x, y + offset_y))
    
    # Create polygon path
    if len(polygon_points) < 3:
        return ""
    
    path_parts = [f"M {polygon_points[0][0]},{polygon_points[0][1]}"]
    for x, y in polygon_points[1:]:
        path_parts.append(f"L {x},{y}")
    path_parts.append("Z")
    path_str = " ".join(path_parts)
    
    return f'<path d="{path_str}" fill="#ffffff" opacity="1"/>'


def create_tapered_polygon_from_path(path_d, progress, base_width=35, num_samples=70):
    """Create a filled polygon from a path string"""
    if progress <= 0:
        return ""
    points = sample_bezier_path(path_d, num_samples)
    if len(points) < 2:
        return ""
    return create_tapered_polygon_from_points(points, progress, base_width)


def create_uniform_polygon_from_points(points, progress, base_width=35):
    """Create a filled polygon with uniform width"""
    if len(points) < 2 or progress <= 0:
        return ""
    
    # Calculate how many points to include based on progress
    num_points_to_use = max(2, int(len(points) * progress))
    visible_points = points[:num_points_to_use]
    
    if len(visible_points) < 2:
        return ""
    
    # Create polygon points - for each point, calculate perpendicular offset
    polygon_points = []
    
    for i, (x, y) in enumerate(visible_points):
        # Uniform width (no taper)
        width = base_width
        
        # Calculate perpendicular direction
        if i < len(visible_points) - 1:
            dx = visible_points[i+1][0] - x
            dy = visible_points[i+1][1] - y
        else:
            dx = x - visible_points[i-1][0]
            dy = y - visible_points[i-1][1]
        
        # Normalize and get perpendicular
        dist = math.sqrt(dx*dx + dy*dy)
        if dist > 0:
            perp_x = -dy / dist
            perp_y = dx / dist
        else:
            perp_x, perp_y = 0, 1
        
        # Add points on both sides
        offset_x = perp_x * width / 2
        offset_y = perp_y * width / 2
        polygon_points.append((x - offset_x, y - offset_y))
    
    # Add points on the other side (in reverse)
    for i in range(len(visible_points) - 1, -1, -1):
        x, y = visible_points[i]
        width = base_width
        
        if i > 0:
            dx = x - visible_points[i-1][0]
            dy = y - visible_points[i-1][1]
        else:
            dx = visible_points[i+1][0] - x
            dy = visible_points[i+1][1] - y
        
        dist = math.sqrt(dx*dx + dy*dy)
        if dist > 0:
            perp_x = -dy / dist
            perp_y = dx / dist
        else:
            perp_x, perp_y = 0, 1
        
        offset_x = perp_x * width / 2
        offset_y = perp_y * width / 2
        polygon_points.append((x + offset_x, y + offset_y))
    
    # Create polygon path
    if len(polygon_points) < 3:
        return ""
    
    path_parts = [f"M {polygon_points[0][0]},{polygon_points[0][1]}"]
    for x, y in polygon_points[1:]:
        path_parts.append(f"L {x},{y}")
    path_parts.append("Z")
    path_str = " ".join(path_parts)
    
    return f'<path d="{path_str}" fill="#ffffff" opacity="1"/>'


def create_tapered_polygon_from_ellipse(cx, cy, rx, ry, progress, base_width=35, num_samples=40):
    """Create a filled polygon from an ellipse"""
    if progress <= 0:
        return ""
    points = sample_ellipse_path(cx, cy, rx, ry, num_samples, overlap=True)
    if len(points) < 2:
        return ""
    return create_tapered_polygon_from_points(points, progress, base_width)


def render_face_svg(face_state, draw_progress=1.0):
    """
    Render a face state to SVG at a specific drawing progress.
    
    Args:
        face_state: FaceState object defining the expression
        draw_progress: 0.0 to 1.0, controls the sequential drawing animation
    
    Returns:
        SVG string
    """
    
    # Animation timing for drawing (same as original)
    # Left eyebrow: 0 to 8%
    # Right eyebrow: 8% to 16%
    # Left eye: 16% to 26%
    # Right eye: 26% to 36%
    # Smile: 40% to end
    
    left_eyebrow_progress = 0
    right_eyebrow_progress = 0
    left_eye_progress = 0
    right_eye_progress = 0
    smile_progress = 0
    
    if draw_progress <= 0.08:
        left_eyebrow_progress = ease_in_out(draw_progress / 0.08)
    else:
        left_eyebrow_progress = 1.0
    
    if draw_progress >= 0.08 and draw_progress <= 0.16:
        right_eyebrow_progress = ease_in_out((draw_progress - 0.08) / 0.08)
    elif draw_progress > 0.16:
        right_eyebrow_progress = 1.0
    
    if draw_progress >= 0.16 and draw_progress <= 0.26:
        left_eye_progress = ease_in_out((draw_progress - 0.16) / 0.10)
    elif draw_progress > 0.26:
        left_eye_progress = 1.0
    
    if draw_progress >= 0.26 and draw_progress <= 0.36:
        right_eye_progress = ease_in_out((draw_progress - 0.26) / 0.10)
    elif draw_progress > 0.36:
        right_eye_progress = 1.0
    
    if draw_progress >= 0.40:
        local_progress = (draw_progress - 0.40) / 0.60
        smile_progress = ease_in_out(min(local_progress, 1.0))
    
    # Create tapered polygons for each facial feature
    left_eyebrow_svg = create_tapered_polygon_from_path(
        face_state.left_eyebrow.to_path(), 
        left_eyebrow_progress, 
        EYEBROW_STROKE_WIDTH
    )
    
    right_eyebrow_svg = create_tapered_polygon_from_path(
        face_state.right_eyebrow.to_path(), 
        right_eyebrow_progress, 
        EYEBROW_STROKE_WIDTH
    )
    
    # Apply eye offsets from state
    left_eye_cy = LEFT_EYE_CY + face_state.left_eye_offset_y
    right_eye_cy = RIGHT_EYE_CY + face_state.right_eye_offset_y
    
    left_eye_svg = create_tapered_polygon_from_ellipse(
        LEFT_EYE_CX, left_eye_cy, 
        EYE_RADIUS_X, EYE_RADIUS_Y, 
        left_eye_progress, 
        FACE_STROKE_WIDTH
    )
    
    right_eye_svg = create_tapered_polygon_from_ellipse(
        RIGHT_EYE_CX, right_eye_cy, 
        EYE_RADIUS_X, EYE_RADIUS_Y, 
        right_eye_progress, 
        FACE_STROKE_WIDTH
    )
    
    # Handle circular mouths like elliptical eyes
    if hasattr(face_state.smile, 'is_circle') and face_state.smile.is_circle:
        # Extract circle parameters
        center_x = face_state.smile.control_x
        center_y = (face_state.smile.start_y + face_state.smile.control_y) / 2
        radius = abs(face_state.smile.control_y - face_state.smile.start_y) / 2
        # Use uniform stroke for circular mouth (30% thinner)
        points = sample_ellipse_path(center_x, center_y, radius, radius, 40, overlap=True)
        if len(points) >= 2:
            smile_svg = create_uniform_polygon_from_points(points, smile_progress, int(FACE_STROKE_WIDTH * 0.7))
        else:
            smile_svg = ""
    else:
        smile_svg = create_tapered_polygon_from_path(
            face_state.smile.to_path(), 
            smile_progress, 
            FACE_STROKE_WIDTH, 
            num_samples=140
        )
    
    # Use state-specific pupil offset if available, otherwise use global default
    pupil_offset_y = face_state.pupil_offset_y if hasattr(face_state, 'pupil_offset_y') else PUPIL_OFFSET_Y
    
    # Build SVG with transparent background
    svg = f'''<?xml version="1.0" encoding="UTF-8"?>
<svg width="{WIDTH}" height="{HEIGHT}" xmlns="http://www.w3.org/2000/svg">
    <!-- Facial features -->
    <g>
        {left_eyebrow_svg}
        {right_eyebrow_svg}
        {left_eye_svg}
        {right_eye_svg}
        {smile_svg}
    </g>
    
    <!-- Pupils (appear after eyes are done) -->
    <circle cx="{LEFT_EYE_CX + PUPIL_OFFSET_X}" cy="{left_eye_cy + pupil_offset_y}" r="{PUPIL_RADIUS}" 
            fill="#ffffff" 
            opacity="{1 if left_eye_progress >= 1.0 else 0}"/>
    <circle cx="{RIGHT_EYE_CX + PUPIL_OFFSET_X}" cy="{right_eye_cy + pupil_offset_y}" r="{PUPIL_RADIUS}" 
            fill="#ffffff" 
            opacity="{1 if right_eye_progress >= 1.0 else 0}"/>
</svg>'''
    
    return svg


def create_idle_loop_animation(state_name, duration_secs=2, fps=30):
    """
    Create an idle loop animation (static fully-drawn expression).
    Shows the completed face for all frames - no drawing animation.
    
    Args:
        state_name: Name of the expression state
        duration_secs: Duration of the animation
        fps: Frames per second
    
    Yields:
        (frame_num, svg_content) tuples
    """
    state = ALL_STATES[state_name]
    total_frames = int(fps * duration_secs)
    
    # Render fully drawn face (draw_progress=1.0) for all frames
    svg_content = render_face_svg(state, draw_progress=1.0)
    
    for frame_num in range(total_frames):
        yield (frame_num, svg_content)


def create_transition_animation(from_state_name, to_state_name, duration_secs=0.5, fps=30):
    """
    Create a transition animation between two expression states.
    
    Args:
        from_state_name: Starting expression state
        to_state_name: Ending expression state
        duration_secs: Duration of the transition
        fps: Frames per second
    
    Yields:
        (frame_num, svg_content) tuples
    """
    state_a = ALL_STATES[from_state_name]
    state_b = ALL_STATES[to_state_name]
    total_frames = int(fps * duration_secs)
    
    for frame_num in range(total_frames):
        # Use actual states on first and last frames to preserve special properties (like is_circle)
        if frame_num == 0:
            current_state = state_a
        elif frame_num == total_frames - 1:
            current_state = state_b
        else:
            # Interpolation progress
            progress = frame_num / (total_frames - 1)
            eased_progress = ease_in_out(progress)
            # Interpolate between states
            current_state = interpolate_states(state_a, state_b, eased_progress)
        
        # Render fully drawn (draw_progress=1.0)
        svg_content = render_face_svg(current_state, draw_progress=1.0)
        yield (frame_num, svg_content)


def create_frames_from_generator(generator, output_dir):
    """
    Convert an animation generator to PNG frames.
    
    Args:
        generator: Generator yielding (frame_num, svg_content) tuples
        output_dir: Directory to save frames
    
    Returns:
        Total number of frames created
    """
    import cairosvg
    
    os.makedirs(output_dir, exist_ok=True)
    frame_count = 0
    
    for frame_num, svg_content in generator:
        png_path = os.path.join(output_dir, f'frame_{frame_num:04d}.png')
        cairosvg.svg2png(
            bytestring=svg_content.encode('utf-8'),
            write_to=png_path,
            output_width=WIDTH,
            output_height=HEIGHT
        )
        frame_count += 1
        
        if (frame_num + 1) % 30 == 0:
            print(f"  {frame_num + 1} frames rendered")
    
    return frame_count

