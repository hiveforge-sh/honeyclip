# YuNet test fixtures (Phase 26)

Offline fixtures for the GPU/ML tests. Automated tests never use the network.

## face_detection_yunet_2026may.onnx

- Source: https://github.com/opencv/opencv_zoo/raw/48b10fa505aeb51fbd127fc60a5c660040e823b7/models/face_detection_yunet/face_detection_yunet_2026may.onnx
- opencv_zoo commit: `48b10fa505aeb51fbd127fc60a5c660040e823b7`
- Size: 229738 bytes
- SHA-256: `ebafce4e3c118d6554634be5c27ab333b4c047a9a8c3faf1d7cf93101c22f0f0`
- Licence: MIT (opencv_zoo model folder LICENSE)

## face_320x320.bgr

Raw BGR24 frame, 320x320x3 = 307200 bytes, of the astronaut test image.

- Source image: https://raw.githubusercontent.com/scikit-image/scikit-image/v0.22.0/skimage/data/astronaut.png
  (512x512, SHA-256 `88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5`)
- Licence: public domain (NASA), per scikit-image `_fetchers.py`
- Command: `ffmpeg -y -i astronaut.png -vf scale=320:320 -pix_fmt bgr24 -f rawvideo face_320x320.bgr`
- SHA-256 of the .bgr: `90ea10f7c35f8c2dd826c757b366e06cbd39a9304a59e6f5c32540e5c904c6e7`
