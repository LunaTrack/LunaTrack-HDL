# ESP32-C5 Firmware

This is an ESP-IDF-oriented pre-board skeleton. It owns setup/normal-mode supervision, the PC reliable-UDP control endpoint, UART forwarding, SPI Slave HD QIO receive-buffer ownership, and UDP forwarding after real hardware exists.

Before board arrival, only the portable protocol library and host vectors are in scope. `main/app_main.c` deliberately does not initialize SPI, Wi-Fi, or GPIO peripherals.

Hardware acceptance requires eight aligned 1,420-byte buffers, at least four posted descriptors, READY asserted only when two descriptors remain usable, and return of a DMA buffer only through the Wi-Fi pbuf free path.
