#!/usr/bin/env python3
"""
Complete the asset generation (generate remaining transition animations).
Run this if generate_all_assets.py was interrupted.
"""

import os
import json
from generate_all_assets import *

def main():
    """Generate only the missing animations"""
    print("Checking for missing animations...")
    
    # Load existing manifest
    manifest_path = os.path.join(OUTPUT_BASE_DIR, 'animations_manifest.json')
    if os.path.exists(manifest_path):
        with open(manifest_path, 'r') as f:
            existing_manifest = json.load(f)
            existing_names = {anim['name'] for anim in existing_manifest['animations']}
    else:
        existing_names = set()
    
    animations = list(existing_manifest['animations']) if os.path.exists(manifest_path) else []
    
    # Generate missing transitions
    state_names = list(ALL_STATES.keys())
    for i, from_state in enumerate(state_names):
        for to_state in state_names[i+1:]:
            # Check both directions
            trans1_name = f'transition_{from_state}_to_{to_state}'
            trans2_name = f'transition_{to_state}_to_{from_state}'
            
            if trans1_name not in existing_names:
                print(f"\n[{from_state} → {to_state}] Generating transition...")
                anim = generate_transition(from_state, to_state, duration_secs=0.5)
                animations.append(anim)
            
            if trans2_name not in existing_names:
                print(f"\n[{to_state} → {from_state}] Generating transition...")
                anim = generate_transition(to_state, from_state, duration_secs=0.5)
                animations.append(anim)
    
    # Generate missing idle loops (in case they're missing)
    for state_name in state_names:
        idle_name = f'idle_{state_name}'
        if idle_name not in existing_names:
            print(f"\n[{state_name}] Generating missing idle loop...")
            anim = generate_idle_loop(state_name, duration_secs=2.5)
            animations.append(anim)
    
    # Check for oneshot animations
    if 'oneshot_hello' not in existing_names:
        print(f"\n[hello] Generating hello animation...")
        hello_anim = generate_hello_animation()
        animations.append(hello_anim)
    
    # Update manifest
    print("\nUpdating manifest...")
    generate_manifest(animations)
    
    print("\n✓ Asset generation complete!")

if __name__ == '__main__':
    main()

