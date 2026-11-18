# Loaded by the shared usbdevice script through its native override mechanism.

usb_write()
{
	OPTS=
	if echo "x$1" | grep -q "^x-"; then
		OPTS=$1
		shift
	fi

	FILE=$1
	shift

	# usb_start passes no value when Type-C is still in host mode.
	# usb_stop passes one explicit empty value, which must still unbind.
	if [ "$FILE" = "$USB_GADGET_DIR/UDC" ] && [ "$#" -eq 0 ]; then
		usb_msg "No UDC available; waiting for USB device role"
		return 0
	fi

	if [ -r "$FILE" ] && [ "$(cat "$FILE")" = "$*" ]; then
		return 0
	fi

	echo $OPTS "$@" > "$FILE"
}

usb_pre_start_hook()
{
	# Do not change descriptors on an already connected gadget.
	if [ -z "$(cat "$USB_GADGET_DIR/UDC")" ]; then
		usb_write "$USB_GADGET_DIR/idProduct" \
			"$(usb_pid "$(echo "$USB_FUNCS" | tr ' ' '_')")"
	fi
}
