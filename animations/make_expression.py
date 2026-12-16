#!/usr/bin/env python3
"""
Simple utility to render and save a face expression as an image.
Usage: python make_expression.py <expression_name>
"""

import sys
import cairosvg
from face_states import ALL_STATES, WIDTH, HEIGHT
from animation_builder import render_face_svg


def make_expression(expression_name, output_path=None):
    """
    Render a face expression and save it as a PNG image.
    
    Args:
        expression_name: Name of the expression (e.g., 'smiley', 'neutral', 'questioning')
        output_path: Optional output file path. Defaults to '<expression_name>.png'
    
    Returns:
        Path to the saved image file
    """
    if expression_name not in ALL_STATES:
        available = ', '.join(ALL_STATES.keys())
        raise ValueError(f"Unknown expression '{expression_name}'. Available: {available}")
    
    state = ALL_STATES[expression_name]
    
    # Render fully drawn face (draw_progress=1.0)
    svg_content = render_face_svg(state, draw_progress=1.0)
    
    # Set default output path if not provided
    if output_path is None:
        output_path = f"{expression_name}.png"
    
    # Convert SVG to PNG
    cairosvg.svg2png(
        bytestring=svg_content.encode('utf-8'),
        write_to=output_path,
        output_width=WIDTH,
        output_height=HEIGHT
    )
    
    print(f"✓ Saved {expression_name} expression to {output_path}")
    return output_path


if __name__ == '__main__':
    if len(sys.argv) < 2:
        print("Usage: python make_expression.py <expression_name> [output_path]")
        print(f"Available expressions: {', '.join(ALL_STATES.keys())}")
        sys.exit(1)
    
    expression_name = sys.argv[1]
    output_path = sys.argv[2] if len(sys.argv) > 2 else None
    
    try:
        make_expression(expression_name, output_path)
    except ValueError as e:
        print(f"Error: {e}")
        sys.exit(1)

