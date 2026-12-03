import time
import cv2
from picamera2 import Picamera2


class CameraStream:
    def __init__(self, source="picamera", width=640, height=480, usb_index=0):
        self.source = source
        self.picam2 = None
        self.cap = None

        if source == "picamera":
            self.picam2 = Picamera2()
            config = self.picam2.create_preview_configuration(
                main={"size": (width, height), "format": "RGB888"}
            )
            self.picam2.configure(config)
            self.picam2.start()
        elif source == "usb":
            self.cap = cv2.VideoCapture(usb_index)
            self.cap.set(cv2.CAP_PROP_FRAME_WIDTH, width)
            self.cap.set(cv2.CAP_PROP_FRAME_HEIGHT, height)
            if not self.cap.isOpened():
                raise RuntimeError(f"Impossibile aprire la camera USB all'indice {usb_index}")
        else:
            raise ValueError("source deve essere 'picamera' o 'usb'")

    def read(self):
        if self.source == "picamera":
            frame = self.picam2.capture_array()
            return frame is not None, frame
        return self.cap.read()

    def release(self):
        if self.picam2 is not None:
            self.picam2.stop()
            self.picam2 = None
        if self.cap is not None:
            self.cap.release()
            self.cap = None

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):
        self.release()


# --- Esempio headless (es. salvataggio periodico o elaborazione) ---
with CameraStream(source="picamera", width=640, height=480) as cam:
    try:
        while True:
            ok, frame = cam.read()
            if not ok:
                break

            # Esempio: calcola luminosità media senza alcuna finestra GUI
            gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
            mean_luma = gray.mean()
            print(f"Luma media: {mean_luma:.1f}", end="\r")
            time.sleep(0.05)
    except KeyboardInterrupt:
        print("\nInterrotto dall'utente.")
