#!/usr/bin/env python3
"""
Face state definitions for expression animations.
Each expression is defined by positions and curves of facial features.
"""

# Display configuration - 600x600 transparent face videos
WIDTH = 600
HEIGHT = 600
CENTER_X = WIDTH / 2
CENTER_Y = HEIGHT / 2

# Common face parameters (scaled down from 2436x1126 to 600x600)
# Scale factor: 600/1126 ≈ 0.533, but we want the face to fill more of the frame
# So we'll use a scale factor of ~0.7 for good padding
SCALE = 0.7

EYE_RADIUS_X = int(65 * SCALE)
EYE_RADIUS_Y = int(80 * SCALE)
EYE_OFFSET_X = int(142 * SCALE)  # Distance from center
EYE_OFFSET_Y = int(80 * SCALE)   # Height above center

EYEBROW_WIDTH = int(200 * SCALE)
EYEBROW_OFFSET_X = int(40 * SCALE)  # Horizontal offset from eye center

# Pupil configuration
PUPIL_RADIUS = int(17.5 * SCALE)
PUPIL_OFFSET_X = int(-30 * SCALE)
PUPIL_OFFSET_Y = int(30 * SCALE)

# Stroke widths
EYEBROW_STROKE_WIDTH = int(30 * SCALE)
FACE_STROKE_WIDTH = int(35 * SCALE)


class FaceState:
    """Represents a complete facial expression state"""
    
    def __init__(self, name, smile, left_eyebrow, right_eyebrow, pupil_offset_y=None, 
                 left_eye_offset_y=None, right_eye_offset_y=None):
        self.name = name
        self.smile = smile
        self.left_eyebrow = left_eyebrow
        self.right_eyebrow = right_eyebrow
        self.pupil_offset_y = pupil_offset_y if pupil_offset_y is not None else PUPIL_OFFSET_Y
        self.left_eye_offset_y = left_eye_offset_y if left_eye_offset_y is not None else 0
        self.right_eye_offset_y = right_eye_offset_y if right_eye_offset_y is not None else 0
    
    def __repr__(self):
        return f"FaceState({self.name})"


class SmileCurve:
    """Defines a smile curve as a quadratic bezier or circle"""
    
    def __init__(self, start_x, start_y, control_x, control_y, end_x, end_y, is_circle=False):
        self.start_x = start_x
        self.start_y = start_y
        self.control_x = control_x
        self.control_y = control_y
        self.end_x = end_x
        self.end_y = end_y
        self.is_circle = is_circle
    
    def to_path(self):
        if self.is_circle:
            # Create a circular path similar to how eyes are ellipses
            # Use a path that approximates a circle using cubic bezier curves
            import math
            center_x = self.control_x
            center_y = (self.start_y + self.control_y) / 2
            radius = abs(self.control_y - self.start_y) / 2
            # Create a circle using 4 cubic bezier curves (approximates a perfect circle)
            # Magic number for circle approximation: 4/3 * tan(π/8) ≈ 0.552
            k = 0.5522847498
            # Start at top of circle
            return (f"M {center_x},{center_y - radius} "
                   f"C {center_x + radius * k},{center_y - radius} {center_x + radius},{center_y - radius * k} {center_x + radius},{center_y} "
                   f"C {center_x + radius},{center_y + radius * k} {center_x + radius * k},{center_y + radius} {center_x},{center_y + radius} "
                   f"C {center_x - radius * k},{center_y + radius} {center_x - radius},{center_y + radius * k} {center_x - radius},{center_y} "
                   f"C {center_x - radius},{center_y - radius * k} {center_x - radius * k},{center_y - radius} {center_x},{center_y - radius} Z")
        else:
            return f"M {self.start_x},{self.start_y} Q {self.control_x},{self.control_y} {self.end_x},{self.end_y}"


class EyebrowCurve:
    """Defines an eyebrow curve as a quadratic bezier"""
    
    def __init__(self, center_x, start_y, end_y, control_y):
        self.center_x = center_x
        self.start_y = start_y
        self.end_y = end_y
        self.control_y = control_y
    
    def to_path(self):
        start_x = self.center_x - EYEBROW_WIDTH / 2
        end_x = self.center_x + EYEBROW_WIDTH / 2
        return f"M {start_x},{self.start_y} Q {self.center_x},{self.control_y} {end_x},{self.end_y}"


def lerp(a, b, t):
    """Linear interpolation between a and b"""
    return a + (b - a) * t


def interpolate_smile(smile_a, smile_b, t):
    """Interpolate between two smile curves"""
    # If either is a circle, convert to bezier-like parameters for smooth interpolation
    # The rendering will handle the transition
    start_a = smile_a
    start_b = smile_b
    
    # If smile_a is a circle, use its center and radius to create bezier-like endpoints
    if hasattr(smile_a, 'is_circle') and smile_a.is_circle:
        radius = abs(smile_a.control_y - smile_a.start_y) / 2
        center_y = (smile_a.start_y + smile_a.control_y) / 2
        # Create bezier curve that approximates circle
        start_a = SmileCurve(
            smile_a.control_x - radius,  # Left side
            center_y,
            smile_a.control_x,
            smile_a.control_y,  # Keep control point
            smile_a.control_x + radius,  # Right side
            center_y,
            is_circle=False
        )
    
    if hasattr(smile_b, 'is_circle') and smile_b.is_circle:
        radius = abs(smile_b.control_y - smile_b.start_y) / 2
        center_y = (smile_b.start_y + smile_b.control_y) / 2
        start_b = SmileCurve(
            smile_b.control_x - radius,
            center_y,
            smile_b.control_x,
            smile_b.control_y,
            smile_b.control_x + radius,
            center_y,
            is_circle=False
        )
    
    return SmileCurve(
        lerp(start_a.start_x, start_b.start_x, t),
        lerp(start_a.start_y, start_b.start_y, t),
        lerp(start_a.control_x, start_b.control_x, t),
        lerp(start_a.control_y, start_b.control_y, t),
        lerp(start_a.end_x, start_b.end_x, t),
        lerp(start_a.end_y, start_b.end_y, t),
        is_circle=False  # Interpolated states are never circles
    )


def interpolate_eyebrow(eyebrow_a, eyebrow_b, t):
    """Interpolate between two eyebrow curves"""
    return EyebrowCurve(
        lerp(eyebrow_a.center_x, eyebrow_b.center_x, t),
        lerp(eyebrow_a.start_y, eyebrow_b.start_y, t),
        lerp(eyebrow_a.end_y, eyebrow_b.end_y, t),
        lerp(eyebrow_a.control_y, eyebrow_b.control_y, t),
    )


def interpolate_states(state_a, state_b, t):
    """Interpolate between two complete face states"""
    return FaceState(
        name=f"{state_a.name}→{state_b.name}",
        smile=interpolate_smile(state_a.smile, state_b.smile, t),
        left_eyebrow=interpolate_eyebrow(state_a.left_eyebrow, state_b.left_eyebrow, t),
        right_eyebrow=interpolate_eyebrow(state_a.right_eyebrow, state_b.right_eyebrow, t),
        pupil_offset_y=lerp(state_a.pupil_offset_y, state_b.pupil_offset_y, t),
        left_eye_offset_y=lerp(state_a.left_eye_offset_y, state_b.left_eye_offset_y, t),
        right_eye_offset_y=lerp(state_a.right_eye_offset_y, state_b.right_eye_offset_y, t),
    )


# ============================================================================
# Expression State Definitions
# ============================================================================

# Eye positions (constant across expressions)
LEFT_EYE_CX = CENTER_X - EYE_OFFSET_X
LEFT_EYE_CY = CENTER_Y - EYE_OFFSET_Y
RIGHT_EYE_CX = CENTER_X + EYE_OFFSET_X
RIGHT_EYE_CY = CENTER_Y - EYE_OFFSET_Y


# NEUTRAL state - calm, relaxed expression
NEUTRAL_SMILE = SmileCurve(
    start_x=CENTER_X - int(250 * SCALE),
    start_y=CENTER_Y + int(100 * SCALE),
    control_x=CENTER_X,
    control_y=CENTER_Y + int(115 * SCALE),
    end_x=CENTER_X + int(250 * SCALE),
    end_y=CENTER_Y + int(100 * SCALE),
)

NEUTRAL_LEFT_EYEBROW = EyebrowCurve(
    center_x=LEFT_EYE_CX - EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(10 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(10 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(40 * SCALE),
)

NEUTRAL_RIGHT_EYEBROW = EyebrowCurve(
    center_x=RIGHT_EYE_CX + EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(10 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(10 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(40 * SCALE),
)

NEUTRAL = FaceState("neutral", NEUTRAL_SMILE, NEUTRAL_LEFT_EYEBROW, NEUTRAL_RIGHT_EYEBROW)


# SMILEY state - happy, friendly expression
SMILEY_SMILE = SmileCurve(
    start_x=CENTER_X - int(578 * SCALE) / 2,
    start_y=CENTER_Y + int(95 * SCALE),
    control_x=CENTER_X + int(70 * SCALE),
    control_y=CENTER_Y + int(95 * SCALE) + int(288 * SCALE),
    end_x=CENTER_X + int(578 * SCALE) / 2,
    end_y=CENTER_Y + int(85 * SCALE),
)

SMILEY_LEFT_EYEBROW = EyebrowCurve(
    center_x= LEFT_EYE_CX - EYEBROW_OFFSET_X,  # 20% closer to center
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(20 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(30 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(70 * SCALE),
)

SMILEY_RIGHT_EYEBROW = EyebrowCurve(
    center_x= RIGHT_EYE_CX + EYEBROW_OFFSET_X,  # 20% closer to center
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(30 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(20 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(70 * SCALE),
)

SMILEY = FaceState("smiley", SMILEY_SMILE, SMILEY_LEFT_EYEBROW, SMILEY_RIGHT_EYEBROW)


# QUESTIONING state - skeptical, raised eyebrow expression
QUESTIONING_SMILE = SmileCurve(
    start_x=CENTER_X - int(500 * SCALE) / 2,
    start_y=CENTER_Y + int(110 * SCALE),
    control_x=CENTER_X,
    control_y=CENTER_Y + int(110 * SCALE) + int(30 * SCALE),
    end_x=CENTER_X + int(500 * SCALE) / 2,
    end_y=CENTER_Y + int(110 * SCALE),
)

QUESTIONING_LEFT_EYEBROW = EyebrowCurve(
    center_x=LEFT_EYE_CX - EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(50 * SCALE) + int(15 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(50 * SCALE) - int(20 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(50 * SCALE) - int(50 * SCALE),
)

QUESTIONING_RIGHT_EYEBROW = EyebrowCurve(
    center_x=RIGHT_EYE_CX + EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(20 * SCALE) - int(10 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(20 * SCALE) + int(30 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(20 * SCALE) + int(40 * SCALE),
)

QUESTIONING = FaceState("questioning", QUESTIONING_SMILE, QUESTIONING_LEFT_EYEBROW, QUESTIONING_RIGHT_EYEBROW)


# THINKING state - contemplative, thoughtful expression
THINKING_SMILE = SmileCurve(
    start_x=CENTER_X - int(260 * SCALE),
    start_y=CENTER_Y + int(90 * SCALE) - int(20 * SCALE),  # Left side higher
    control_x=CENTER_X,
    control_y=CENTER_Y + int(90 * SCALE) + int(80 * SCALE),
    end_x=CENTER_X + int(260 * SCALE),
    end_y=CENTER_Y + int(90 * SCALE),
)

THINKING_LEFT_EYEBROW = EyebrowCurve(
    center_x=LEFT_EYE_CX - EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(30 * SCALE) + int(10 * SCALE) - int(30 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(30 * SCALE) - int(15 * SCALE) - int(30 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(30 * SCALE) - int(55 * SCALE) - int(30 * SCALE),
)

THINKING_RIGHT_EYEBROW = EyebrowCurve(
    center_x=RIGHT_EYE_CX + EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(10 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(15 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(15 * SCALE),
)

THINKING = FaceState("thinking", THINKING_SMILE, THINKING_LEFT_EYEBROW, THINKING_RIGHT_EYEBROW, 
                     pupil_offset_y=int(-40 * SCALE),  # Pupils even higher up
                     left_eye_offset_y=int(-30 * SCALE))  # Left eye moves up 30px


# SURPRISED state - wide-eyed, open-mouthed expression
# Circular "O" mouth - using circle rendering
SURPRISED_SMILE = SmileCurve(
    start_x=CENTER_X,  # Top of circle
    start_y=CENTER_Y + int(100 * SCALE),
    control_x=CENTER_X,  # Center X
    control_y=CENTER_Y + int(100 * SCALE) + int(130 * SCALE),  # Bottom of circle
    end_x=CENTER_X,  # Same as start for full circle
    end_y=CENTER_Y + int(100 * SCALE),
    is_circle=True
)

SURPRISED_LEFT_EYEBROW = EyebrowCurve(
    center_x=LEFT_EYE_CX - EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(60 * SCALE) + int(10 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(60 * SCALE) - int(10 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(60 * SCALE) - int(60 * SCALE),
)

SURPRISED_RIGHT_EYEBROW = EyebrowCurve(
    center_x=RIGHT_EYE_CX + EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(60 * SCALE) - int(10 * SCALE),
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(60 * SCALE) + int(10 * SCALE),
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(60 * SCALE) - int(60 * SCALE),
)

SURPRISED = FaceState("surprised", SURPRISED_SMILE, SURPRISED_LEFT_EYEBROW, SURPRISED_RIGHT_EYEBROW)


# ANGRY state - frowning, lowered eyebrows expression
ANGRY_SMILE = SmileCurve(
    start_x=CENTER_X - int(250 * SCALE),
    start_y=CENTER_Y + int(100 * SCALE) + int(25 * SCALE),  # Moved down
    control_x=CENTER_X,
    control_y=CENTER_Y + int(100 * SCALE) + int(25 * SCALE) - int(80 * SCALE),  # Deeper downward curve, moved down
    end_x=CENTER_X + int(250 * SCALE),
    end_y=CENTER_Y + int(100 * SCALE) + int(25 * SCALE),  # Moved down
)

ANGRY_LEFT_EYEBROW = EyebrowCurve(
    center_x=LEFT_EYE_CX - EYEBROW_OFFSET_X + int(20 * SCALE),  # Moved inward
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(40 * SCALE) - int(20 * SCALE),  # Outer side lower
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(40 * SCALE) + int(10 * SCALE),  # Inner side higher (tilt down toward outer)
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(40 * SCALE) + int(30 * SCALE),  # Lower control point
)

ANGRY_RIGHT_EYEBROW = EyebrowCurve(
    center_x=RIGHT_EYE_CX + EYEBROW_OFFSET_X - int(20 * SCALE),  # Moved inward
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(40 * SCALE) + int(10 * SCALE),  # Inner side higher
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(40 * SCALE) - int(20 * SCALE),  # Outer side lower (tilt down toward outer)
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(40 * SCALE) + int(30 * SCALE),  # Lower control point
)

ANGRY = FaceState("angry", ANGRY_SMILE, ANGRY_LEFT_EYEBROW, ANGRY_RIGHT_EYEBROW)


# SAD state - downturned mouth, slightly raised inner eyebrows
SAD_SMILE = SmileCurve(
    start_x=CENTER_X - int(578 * SCALE) / 2,
    start_y=CENTER_Y + int(85 * SCALE) + int(150 * SCALE),  # Moved even more down
    control_x=CENTER_X + int(70 * SCALE),
    control_y=CENTER_Y + int(95 * SCALE) + int(150 * SCALE) - int(288 * SCALE),  # Control point above (creates downward curve), moved down
    end_x=CENTER_X + int(578 * SCALE) / 2,
    end_y=CENTER_Y + int(95 * SCALE) + int(150 * SCALE),  # Moved even more down
)

SAD_LEFT_EYEBROW = EyebrowCurve(
    center_x=LEFT_EYE_CX - EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(5 * SCALE),  # Outer side higher (tilt inward)
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(35 * SCALE),  # Inner side lower (more tilt)
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(50 * SCALE),
)

SAD_RIGHT_EYEBROW = EyebrowCurve(
    center_x=RIGHT_EYE_CX + EYEBROW_OFFSET_X,
    start_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(35 * SCALE),  # Inner side lower (more tilt)
    end_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) + int(5 * SCALE),  # Outer side higher (tilt inward)
    control_y=CENTER_Y - EYE_OFFSET_Y - int(140 * SCALE) - int(50 * SCALE),
)

SAD = FaceState("sad", SAD_SMILE, SAD_LEFT_EYEBROW, SAD_RIGHT_EYEBROW)


# All available states
ALL_STATES = {
    "neutral": NEUTRAL,
    "smiley": SMILEY,
    "questioning": QUESTIONING,
    "thinking": THINKING,
    "surprised": SURPRISED,
    "angry": ANGRY,
    "sad": SAD,
}

