import serial
from PIL import Image


# laptop script that opens serial port, waits for one grey picture from the fpga, writes it to a png

SERIAL_PORT_NAME = "/dev/cu.usbserial-8874042402F11"
PICTURE_NAME = "board01.png"

BAUD_RATE = 115200
WIDTH = 1280
HEIGHT = 720

ser = serial.Serial(SERIAL_PORT_NAME,BAUD_RATE)
print("Serial port initialized")

print("Press btn[1] on the board")
picture = b""
for row in range(HEIGHT):
    picture = picture + ser.read(WIDTH) # waits here for one whole row
    if ((row+1)%20==0):
        print(f"{row+1} of {HEIGHT} rows complete")

# L is lumiinance, so one grey byte per pixel
Image.frombytes("L",(WIDTH,HEIGHT),  picture).save(PICTURE_NAME)
print(f"Picture saved to {PICTURE_NAME}")
