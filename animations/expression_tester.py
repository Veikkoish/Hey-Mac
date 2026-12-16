#!/usr/bin/env python3
"""
Expression Tester - Tkinter version

Requires Tk 8.6+. Apple's system Tk 8.5.9 (/usr/bin/python3) does not render
canvas contents on modern macOS - the window shows only the native buttons.
Run via run_tester.sh, which uses the Homebrew-Python venv.
"""

import base64
import json
from io import BytesIO
from pathlib import Path
import tkinter as tk
from PIL import Image


DISPLAY_SIZE = 760
BG_RGB = (44, 44, 44)  # #2C2C2C


class MediaPlayer(tk.Canvas):
    """Widget that plays PNG frame sequences"""

    def __init__(self, parent):
        super().__init__(
            parent,
            width=DISPLAY_SIZE,
            height=DISPLAY_SIZE,
            bg="#2C2C2C",
            highlightthickness=0,
            bd=0,
        )

        self.frames = []
        self.current_frame = 0
        self.is_playing = False
        self.loop = False
        self.completion_callback = None
        self.timer_id = None
        self._image_id = None
        self._photo_ref = None  # keep reference so Tk does not GC the image
        self._cache = {}  # frames_dir -> list[PhotoImage]

    def _png_to_photo(self, frame_file):
        """Load a PNG, flatten it onto the player background and hand it to Tk.

        Uses native tk.PhotoImage rather than PIL ImageTk, which shows blank
        frames on some macOS Tk builds.
        """
        img = Image.open(frame_file).convert("RGBA")
        img.thumbnail((DISPLAY_SIZE, DISPLAY_SIZE), Image.Resampling.LANCZOS)

        # Flatten alpha onto the player background so nothing is lost
        background = Image.new("RGBA", img.size, (*BG_RGB, 255))
        flat = Image.alpha_composite(background, img).convert("RGB")

        # Pad to square canvas size if needed
        if flat.size != (DISPLAY_SIZE, DISPLAY_SIZE):
            canvas = Image.new("RGB", (DISPLAY_SIZE, DISPLAY_SIZE), BG_RGB)
            x = (DISPLAY_SIZE - flat.width) // 2
            y = (DISPLAY_SIZE - flat.height) // 2
            canvas.paste(flat, (x, y))
            flat = canvas

        buffer = BytesIO()
        flat.save(buffer, format="PNG")
        return tk.PhotoImage(master=self, data=base64.b64encode(buffer.getvalue()))

    def _show_frame(self, index):
        photo = self.frames[index]
        self._photo_ref = photo
        if self._image_id is None:
            self._image_id = self.create_image(
                DISPLAY_SIZE // 2,
                DISPLAY_SIZE // 2,
                image=photo,
                anchor="center",
            )
        else:
            self.itemconfig(self._image_id, image=photo)

    def play_frames(self, frames_dir, fps=30, loop=False, reverse=False, on_complete=None):
        """Play PNG frame sequence (forward or reverse)"""
        self.stop()

        frames_path = Path(frames_dir)
        if not frames_path.exists():
            print(f"❌ Frames not found: {frames_dir}")
            return False

        frame_files = sorted(frames_path.glob("frame_*.png"))
        if not frame_files:
            print(f"❌ No frames found in: {frames_dir}")
            return False

        direction = "⏪ reverse" if reverse else "▶️  forward"
        print(f"{direction}: {len(frame_files)} frames from: {frames_path.name}")

        cache_key = str(frames_path)
        cached = self._cache.get(cache_key)

        if cached is None:
            # Show the frame we're about to start on before decoding the rest,
            # so the window isn't blank while a long sequence loads.
            preview_index = len(frame_files) - 1 if reverse else 0
            preview = self._png_to_photo(frame_files[preview_index])
            self.frames = [preview]
            self.current_frame = 0
            self.is_playing = True
            self._show_frame(0)
            self.update_idletasks()

            cached = [
                preview if i == preview_index else self._png_to_photo(f)
                for i, f in enumerate(frame_files)
            ]
            self._cache[cache_key] = cached

        self.frames = list(reversed(cached)) if reverse else cached
        self.current_frame = 0
        self.loop = loop
        self.completion_callback = on_complete
        self.is_playing = True
        self._show_frame(0)

        interval = max(1, int(1000 / fps))
        self.timer_id = self.after(interval, self._next_frame, interval)
        return True

    def _next_frame(self, interval):
        """Show next frame"""
        if not self.is_playing or not self.frames:
            return

        self.current_frame += 1

        if self.current_frame >= len(self.frames):
            if self.loop:
                self.current_frame = 0
                self._show_frame(self.current_frame)
                self.timer_id = self.after(interval, self._next_frame, interval)
            else:
                self.stop()
                self._show_frame(len(self.frames) - 1)
                if self.completion_callback:
                    self.completion_callback()
        else:
            self._show_frame(self.current_frame)
            self.timer_id = self.after(interval, self._next_frame, interval)

    def stop(self):
        """Stop playback"""
        self.is_playing = False
        if self.timer_id:
            self.after_cancel(self.timer_id)
            self.timer_id = None


class ExpressionTester:
    def __init__(self, root):
        self.root = root
        self.root.title("Expression Tester")
        self.root.configure(bg="#353535")

        self.current_state = "smiley"
        self.is_transitioning = False
        self.manifest = None
        self.animations = {}
        self.idle_animations = {}
        self.transitions = {}

        self.load_manifest()
        self.init_ui()
        self.fit_window()

        # Start with oneshot_hello (draws smiley from scratch)
        self.root.after(2000, self.play_oneshot_hello)

    def load_manifest(self):
        """Load the animations manifest"""
        manifest_path = Path(__file__).parent / "assets" / "animations_manifest.json"
        with open(manifest_path) as f:
            self.manifest = json.load(f)

        print(f"📋 Loaded manifest: {len(self.manifest['animations'])} assets")

        # Index animations
        for anim in self.manifest['animations']:
            self.animations[anim['name']] = anim

            if anim['type'] == 'idle_image':
                self.idle_animations[anim['state']] = anim
            elif anim['type'] == 'transition':
                key = (anim['from_state'], anim['to_state'])
                self.transitions[key] = anim

        print(f"   Idle images: {len(self.idle_animations)}")
        print(f"   Transitions: {len(self.transitions)}")

    def init_ui(self):
        """Initialize the UI"""
        # Add top padding
        top_frame = tk.Frame(self.root, bg="#353535", height=10)
        top_frame.pack(fill=tk.X)

        # Media player (plays frame sequences)
        self.media_player = MediaPlayer(self.root)
        self.media_player.pack()

        # Expression buttons
        buttons_frame = tk.Frame(self.root, bg="#353535")
        buttons_frame.pack(fill=tk.X, padx=10, pady=10)

        states = self.manifest['states']
        self.expression_buttons = {}

        for i, state in enumerate(states):
            btn = tk.Button(
                buttons_frame,
                text=state.title(),
                font=("Arial", 16),
                bg="#4CAF50",
                fg="#1a1a1a",
                activebackground="#45a049",
                activeforeground="#1a1a1a",
                bd=0,
                padx=5,
                pady=10,
                cursor="hand2",
                command=lambda s=state: self.request_expression(s)
            )
            btn.pack(side=tk.LEFT, expand=True, fill=tk.BOTH, padx=1)
            self.expression_buttons[state] = btn

        self.update_button_states()

    def fit_window(self):
        """Size the window to whatever the canvas and buttons ask for.

        Keeps the window in sync with DISPLAY_SIZE instead of a hardcoded
        geometry that would clip the canvas and push the buttons off-screen.
        """
        self.root.update_idletasks()
        width = self.root.winfo_reqwidth()
        height = self.root.winfo_reqheight()
        self.root.geometry(f"{width}x{height}")
        self.root.minsize(width, height)

    def play_oneshot_hello(self):
        """Play the hello animation (draws smiley from scratch)"""
        print("\n👋 Playing hello animation...")

        # Find oneshot_hello animation
        hello_anim = None
        for anim in self.manifest['animations']:
            if anim['name'] == 'oneshot_hello':
                hello_anim = anim
                break

        if not hello_anim:
            print("❌ Hello animation not found!")
            return

        frames_path = Path(__file__).parent / "assets" / hello_anim['frames_path']

        # Play hello animation once, then hold on last frame (completed smiley)
        self.media_player.play_frames(frames_path, fps=30, loop=False, on_complete=self.on_hello_complete)

    def on_hello_complete(self):
        """Called when hello animation finishes"""
        print("✅ Hello complete - showing smiley")
        self.current_state = "smiley"
        self.update_button_states()

    def play_transition(self, from_state, to_state):
        """Play a transition animation (bidirectional)"""
        # Try forward direction first
        key_forward = (from_state, to_state)
        key_reverse = (to_state, from_state)

        anim = None
        reverse = False

        if key_forward in self.transitions:
            anim = self.transitions[key_forward]
            reverse = False
        elif key_reverse in self.transitions:
            # Play reverse direction
            anim = self.transitions[key_reverse]
            reverse = True
        else:
            print(f"⚠️  No transition found for {from_state} → {to_state}")
            return

        frames_path = Path(__file__).parent / "assets" / anim['frames_path']

        self.is_transitioning = True
        self.target_state = to_state
        self.update_button_states()

        # Play transition (forward or reverse), hold on last frame when complete
        self.media_player.play_frames(frames_path, fps=30, loop=False, reverse=reverse, on_complete=self.on_transition_complete)

    def request_expression(self, new_state):
        """Request a change to a new expression"""
        if new_state == self.current_state:
            print(f"ℹ️  Already in state: {new_state}")
            return

        if self.is_transitioning:
            print(f"⏸️  Ignoring request (currently transitioning)")
            return

        print(f"\n🎭 Expression change: {self.current_state} → {new_state}")
        self.play_transition(self.current_state, new_state)

    def on_transition_complete(self):
        """Handle transition completion"""
        if self.is_transitioning:
            print(f"✅ Transition complete - holding on {self.target_state}")
            self.current_state = self.target_state
            self.is_transitioning = False
            self.update_button_states()
            # Last frame of transition is already showing - just update state

    def update_button_states(self):
        """Update button visual states"""
        for state, btn in self.expression_buttons.items():
            if state == self.current_state:
                btn.config(
                    bg="#2196F3",
                    fg="#1a1a1a",
                    activebackground="#1976D2",
                    activeforeground="#1a1a1a",
                    relief="solid",
                    bd=3
                )
            else:
                btn.config(
                    bg="#4CAF50",
                    fg="#1a1a1a",
                    activebackground="#45a049",
                    activeforeground="#1a1a1a",
                    relief="flat",
                    bd=0
                )


def main():
    root = tk.Tk()

    print("🎬 Expression Tester starting (Tkinter + PIL)...")
    app = ExpressionTester(root)

    root.mainloop()


if __name__ == '__main__':
    main()
