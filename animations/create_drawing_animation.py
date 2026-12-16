#!/usr/bin/env python3
"""
Create a drawing animation (face draws from scratch) for initial reveal.
This is separate from idle loops which show the completed face.
"""

import os
from animation_builder import *
from generate_all_assets import convert_frames_to_video, FPS, OUTPUT_BASE_DIR, FRAMES_DIR, VIDEOS_DIR, VIDEO_FORMAT


def create_drawing_animation(state_name, duration_secs=2.0, fps=30):
    """
    Create an animation where the face draws from scratch.
    
    Args:
        state_name: Name of the expression state
        duration_secs: Duration of the drawing animation
        fps: Frames per second
    
    Yields:
        (frame_num, svg_content) tuples
    """
    state = ALL_STATES[state_name]
    total_frames = int(fps * duration_secs)
    
    for frame_num in range(total_frames):
        # Animate drawing from 0 to 1
        progress = frame_num / (total_frames - 1)
        svg_content = render_face_svg(state, draw_progress=progress)
        yield (frame_num, svg_content)


def generate_drawing_animation(state_name, duration_secs=2.0):
    """Generate a drawing animation for a specific state"""
    print(f"\n[{state_name}] Generating drawing animation...")
    
    # Create frames
    frames_dir = os.path.join(FRAMES_DIR, f'drawing_{state_name}')
    generator = create_drawing_animation(state_name, duration_secs, FPS)
    
    frame_count = 0
    os.makedirs(frames_dir, exist_ok=True)
    
    for frame_num, svg_content in generator:
        import cairosvg
        png_path = os.path.join(frames_dir, f'frame_{frame_num:04d}.png')
        cairosvg.svg2png(
            bytestring=svg_content.encode('utf-8'),
            write_to=png_path,
            output_width=WIDTH,
            output_height=HEIGHT
        )
        frame_count += 1
        
        if (frame_num + 1) % 30 == 0:
            print(f"  {frame_num + 1} frames rendered")
    
    # Convert to video
    ext = '.mov' if VIDEO_FORMAT == 'prores4444' else '.mp4'
    video_path = os.path.join(VIDEOS_DIR, f'drawing_{state_name}{ext}')
    convert_frames_to_video(frames_dir, video_path, FPS, VIDEO_FORMAT)
    
    print(f"  ✓ Created drawing_{state_name} ({frame_count} frames, {duration_secs}s)")
    
    return {
        'name': f'drawing_{state_name}',
        'type': 'oneshot',
        'returns_to': state_name,
        'duration': duration_secs,
        'fps': FPS,
        'frame_count': frame_count,
        'video_path': f'videos/drawing_{state_name}{ext}',
        'frames_path': f'frames/drawing_{state_name}/'
    }


def main():
    """Generate drawing animations for all states"""
    print("=" * 60)
    print("GENERATING DRAWING ANIMATIONS")
    print("=" * 60)
    
    os.makedirs(OUTPUT_BASE_DIR, exist_ok=True)
    os.makedirs(FRAMES_DIR, exist_ok=True)
    os.makedirs(VIDEOS_DIR, exist_ok=True)
    
    animations = []
    
    for state_name in ALL_STATES.keys():
        anim = generate_drawing_animation(state_name, duration_secs=2.0)
        animations.append(anim)
    
    print(f"\n✓ Generated {len(animations)} drawing animations")
    print("These can be used for initial reveal or 'hello' sequences")


if __name__ == '__main__':
    main()

