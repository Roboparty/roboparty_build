# X5 carrier board (RDK X5 module)
BOARD_NAME="X5 Carrier"
BOARD_VENDOR="roboparty"
BOARDFAMILY="hobot-x5"
BOARD_MAINTAINER="wentywenty"
INTRODUCED="2026"

# The RDK X5 module boots from its on-board Miniboot/U-Boot. The removable
# image starts at 4 MiB and contains no bootloader, same as rdk-x5.
BOOTCONFIG="none"
BOOT_FDT_FILE="hobot/x5-carrier.dtb"
SERIALCON="ttyS0:115200"

KERNEL_TARGET="vendor-rt"
KERNEL_TEST_TARGET="vendor-rt"

# Keep the D-Robotics userspace stack; no minimal image.
BOARD_MINIMAL_ONLY="no"
KERNEL_HAS_WORKING_HEADERS="yes"
