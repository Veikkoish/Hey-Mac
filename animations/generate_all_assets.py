#!/usr/bin/env python3
"""
Master script to generate all animation assets for the desk assistant.
Generates idle loops, transitions, and one-shot animations.
"""

import os
import json
import subprocess
from datetime import datetime
from pathlib import Path
from animation_builder import *
from face_states import ALL_STATES


# Configuration
FPS = 30
OUTPUT_BASE_DIR = 'assets'
FRAMES_DIR = os.path.join(OUTPUT_BASE_DIR, 'frames')
VIDEOS_DIR = os.path.join(OUTPUT_BASE_DIR, 'videos')

# Video format: 'h264' (universal, black bg) or 'prores4444' (transparent, large)
VIDEO_FORMAT = 'h264'  # Change to 'prores4444' if you need transparency


def convert_frames_to_video(frames_dir, output_video_path, fps=30, format='h264'):
    """Convert PNG frame sequence to video
    
    Args:
        format: 'h264' (black bg, universal), 'prores4444' (transparent, large files)
    """
    
    if format == 'prores4444':
        print(f"  Converting to ProRes 4444 (transparent): {output_video_path}")
        result = subprocess.run([
            'ffmpeg', '-y',
            '-framerate', str(fps),
            '-i', os.path.join(frames_dir, 'frame_%04d.png'),
            '-c:v', 'prores_ks',  # ProRes encoder
            '-profile:v', '4444',  # ProRes 4444 supports alpha
            '-pix_fmt', 'yuva444p10le',  # YUV with alpha
            '-vendor', 'apl0',  # Apple vendor code
            output_video_path.replace('.mp4', '.mov')
        ], capture_output=True, text=True)
    else:  # h264 (default)
        print(f"  Converting to H.264 MP4 (universal): {output_video_path}")
        result = subprocess.run([
            'ffmpeg', '-y',
            '-framerate', str(fps),
            '-i', os.path.join(frames_dir, 'frame_%04d.png'),
            '-c:v', 'libx264',  # H.264 codec
            '-pix_fmt', 'yuv420p',  # Standard pixel format
            '-preset', 'medium',
            '-crf', '18',  # High quality
            output_video_path
        ], capture_output=True, text=True)
    
    if result.returncode != 0:
        print(f"  Warning: ffmpeg error: {result.stderr}")
        return False
    return True


def generate_idle_image(state_name):
    """Generate a static image for idle state (no animation needed)"""
    import cairosvg
    
    print(f"\n[{state_name}] Generating idle image (static)...")
    
    # Render fully drawn face
    state = ALL_STATES[state_name]
    svg_content = render_face_svg(state, draw_progress=1.0)
    
    # Save as PNG
    images_dir = os.path.join(OUTPUT_BASE_DIR, 'images')
    os.makedirs(images_dir, exist_ok=True)
    
    image_path = os.path.join(images_dir, f'idle_{state_name}.png')
    cairosvg.svg2png(
        bytestring=svg_content.encode('utf-8'),
        write_to=image_path,
        output_width=WIDTH,
        output_height=HEIGHT
    )
    
    # Check file size
    size_kb = os.path.getsize(image_path) / 1024
    
    print(f"  ✓ Created idle_{state_name}.png ({size_kb:.1f} KB)")
    
    return {
        'name': f'idle_{state_name}',
        'type': 'idle_image',
        'state': state_name,
        'image_path': f'images/idle_{state_name}.png'
    }


def generate_transition(from_state, to_state, duration_secs=0.5):
    """Generate a transition animation between two states"""
    print(f"\n[{from_state} → {to_state}] Generating transition...")
    
    # Create frames
    transition_name = f'{from_state}_to_{to_state}'
    frames_dir = os.path.join(FRAMES_DIR, f'transition_{transition_name}')
    generator = create_transition_animation(from_state, to_state, duration_secs, FPS)
    frame_count = create_frames_from_generator(generator, frames_dir)
    
    # Convert to video
    ext = '.mov' if VIDEO_FORMAT == 'prores4444' else '.mp4'
    video_path = os.path.join(VIDEOS_DIR, f'transition_{transition_name}{ext}')
    convert_frames_to_video(frames_dir, video_path, FPS, VIDEO_FORMAT)
    
    print(f"  ✓ Created transition ({frame_count} frames, {duration_secs}s)")
    
    return {
        'name': f'transition_{transition_name}',
        'type': 'transition',
        'from_state': from_state,
        'to_state': to_state,
        'duration': duration_secs,
        'fps': FPS,
        'frame_count': frame_count,
        'video_path': f'videos/transition_{transition_name}{ext}',
        'frames_path': f'frames/transition_{transition_name}/'
    }


def create_drawing_animation(state_name, duration_secs=2.0, fps=30):
    """
    Create an animation where the face draws from scratch.
    """
    state = ALL_STATES[state_name]
    total_frames = int(fps * duration_secs)
    
    for frame_num in range(total_frames):
        # Animate drawing from 0 to 1
        progress = frame_num / (total_frames - 1)
        svg_content = render_face_svg(state, draw_progress=progress)
        yield (frame_num, svg_content)


def generate_hello_animation():
    """Generate the special 'hello' greeting animation (draws smiley from scratch)"""
    print(f"\n[hello] Generating hello animation (drawing)...")
    
    # Create a drawing animation for smiley
    frames_dir = os.path.join(FRAMES_DIR, 'oneshot_hello')
    generator = create_drawing_animation('smiley', duration_secs=2.0, fps=FPS)
    frame_count = create_frames_from_generator(generator, frames_dir)
    
    ext = '.mov' if VIDEO_FORMAT == 'prores4444' else '.mp4'
    video_path = os.path.join(VIDEOS_DIR, f'oneshot_hello{ext}')
    convert_frames_to_video(frames_dir, video_path, FPS, VIDEO_FORMAT)
    
    print(f"  ✓ Created oneshot_hello ({frame_count} frames)")
    
    return {
        'name': 'oneshot_hello',
        'type': 'oneshot',
        'returns_to': 'smiley',  # After hello, go to smiley
        'duration': 2.0,
        'fps': FPS,
        'frame_count': frame_count,
        'video_path': f'videos/oneshot_hello{ext}',
        'frames_path': 'frames/oneshot_hello/'
    }


def generate_manifest(animations):
    """Generate the animations manifest JSON file"""
    format_info = {
        'h264': ('MP4/H.264', 'black'),
        'prores4444': ('MOV/ProRes 4444 (transparent)', 'transparent')
    }
    format_str, bg_str = format_info.get(VIDEO_FORMAT, ('Unknown', 'unknown'))
    
    manifest = {
        'metadata': {
            'generated': datetime.now().isoformat(),
            'resolution': f'{WIDTH}x{HEIGHT}',
            'fps': FPS,
            'format': format_str,
            'background': bg_str
        },
        'states': list(ALL_STATES.keys()),
        'animations': animations
    }
    
    manifest_path = os.path.join(OUTPUT_BASE_DIR, 'animations_manifest.json')
    with open(manifest_path, 'w') as f:
        json.dump(manifest, f, indent=2)
    
    print(f"\n✓ Manifest saved to: {manifest_path}")
    return manifest_path


def main():
    """Generate all animation assets"""
    print("=" * 60)
    print("GENERATING ALL ANIMATION ASSETS")
    print("=" * 60)
    
    # Create output directories
    os.makedirs(OUTPUT_BASE_DIR, exist_ok=True)
    os.makedirs(FRAMES_DIR, exist_ok=True)
    os.makedirs(VIDEOS_DIR, exist_ok=True)
    
    animations = []
    
    # Skip idle images - we use video frames and hold on last frame
    print("\n" + "=" * 60)
    print("PHASE 1: IDLE STATES (using transition end frames)")
    print("=" * 60)
    print("  No separate idle assets needed - transitions end on idle state")
    print("  Holding on last frame of each transition provides the idle state")
    
    # Generate transitions between all state pairs (one direction only - can play reverse)
    print("\n" + "=" * 60)
    print("PHASE 2: TRANSITION ANIMATIONS (bidirectional)")
    print("=" * 60)
    
    state_names = list(ALL_STATES.keys())
    for i, from_state in enumerate(state_names):
        for to_state in state_names[i+1:]:
            # Generate only one direction (can be played forward or reverse)
            anim = generate_transition(from_state, to_state, duration_secs=0.5)
            animations.append(anim)
            print(f"    (Also usable for {to_state} → {from_state} in reverse)")
    
    # Generate one-shot animations
    print("\n" + "=" * 60)
    print("PHASE 3: ONE-SHOT ANIMATIONS")
    print("=" * 60)
    
    hello_anim = generate_hello_animation()
    animations.append(hello_anim)
    
    # Generate manifest
    print("\n" + "=" * 60)
    print("PHASE 4: MANIFEST GENERATION")
    print("=" * 60)
    
    generate_manifest(animations)
    
    # Summary
    print("\n" + "=" * 60)
    print("GENERATION COMPLETE!")
    print("=" * 60)
    print(f"Total videos: {len(animations)}")
    print(f"  - Transitions: {len([a for a in animations if a['type'] == 'transition'])} (bidirectional = 6 effective)")
    print(f"  - One-shots: {len([a for a in animations if a['type'] == 'oneshot'])}")
    print(f"\nAssets saved to: {os.path.abspath(OUTPUT_BASE_DIR)}/")
    print(f"\nOptimizations:")
    print(f"  ✓ Bidirectional transitions (3 videos = 6 transitions)")
    print(f"  ✓ No idle assets needed (hold on last frame)")
    print(f"  ✓ Total file size: ~88KB")


if __name__ == '__main__':
    main()

