# Smart Home & CCTV Services

[← Security Services](06-security-services.md) · [Contents](../README.md#docs) · [Photos & Documents →](08-photos-and-documents.md)

This next chapter is all about the smart home and the CCTV system. Because these systems rely so heavily on talking to each other locally, let's start with the glue that holds them together.

## Mosquitto

Let's start with Mosquitto because it is the foundational layer for the other services to communicate. Mosquitto is simply an MQTT broker. It doesn't have a UI, it doesn't need an internet connection, and in fact, internet access is completely blocked because it runs on an isolated, internal Podman network!

Its sole purpose is to act as a local data bus so that Zigbee2MQTT and Frigate can send their messages to Home Assistant in real-time.

---

## Zigbee2MQTT

*(image: Zigbee2MQTT)*

Zigbee2MQTT (Z2M) is the service that directly translates raw Zigbee radio signals into standard MQTT text messages. It manages the physical Zigbee coordinator (the hardware that actually talks to your smart plugs, temperature sensors, etc.).

For my setup, I use the **Sonoff ZBDongle-E** connected directly to the server via USB. It works flawlessly, but to get the best stability, you usually need to flash its firmware. In my case, I currently use version `8.2.2` from `[repo link]`, and I can confirm it is highly stable.

### Flashing the Dongle
If you ever need to flash the software, you don't need to install a bunch of random tools. The `zigbee2mqtt` Ansible role already sets up a Python virtual environment specifically for this, pre-loaded with [universal-silabs-flasher](https://github.com/NabuCasa/universal-silabs-flasher).

> [!CAUTION]
> **Hardware Compatibility Note:**
> Flashing procedures vary significantly depending on your coordinator's chipset. The instructions below were specifically tested with the **Sonoff ZBDongle-E**. If you are using a different model, **do not run this tool**. Please consult the official documentation for your specific coordinator before attempting to flash new firmware.

To flash the dongle, first find out what your connected coordinator is named in the OS (usually `/dev/ttyACM0` or `/dev/ttyUSB0`), activate the virtual environment, and run the flasher:

```bash
# Activate the Ansible-created python venv
source ~/tools/universal-silabs-flasher/venv/bin/activate

# Run the flasher tool
universal-silabs-flasher \
    --device /dev/ttyUSB0 \
    --bootloader-reset rts_dtr \
    flash \
    --firmware firmware_file_name.gbl
```

*(Make sure to change the `--device` and `--firmware` flags to match your actual setup).*

It should take about a minute to complete. Once done, you have a solid coordinator ready to pair with Z2M. From there, Z2M simply grabs the data from all your physical devices and pushes it straight to Mosquitto, making it instantly available in Home Assistant.

---

## Home Assistant

*(image: Home Assistant)*

Home Assistant is what manages the smart home devices, the dashboards and the automations. It can be installed as a whole operating system on its own machine (HAOS), but here it runs as a container like everything else.

Are there any drawbacks? Unfortunately, one: running as a container, it doesn't support add-ons. Add-ons are extensions that HAOS runs as separate containers next to Home Assistant. Standard integrations and the new Marketplace work fine.

Most things here are not managed by Ansible, but in Home Assistant itself. Ansible gives it the container, its networks and a minimal `configuration.yaml`; the rest is set up in its UI. Home Assistant keeps moving settings from YAML to the UI anyway (recently the reverse-proxy `http:` settings, like trusted proxies). The Ansible role used to install HACS too, but recent versions of Home Assistant have it built in as the Marketplace, so those tasks were removed.

### Integrations

Looking at the other services in the homelab, a lot of interesting integrations are possible:

* **MQTT** - talks with Frigate and Zigbee2MQTT through Mosquitto.
* **NUT** - the UPS, for automations around power cuts and the battery.
* **OpenRGB** - automations for the case LEDs; it talks with the OpenRGB container.
* **Frigate** - cameras, detections and recordings right in Home Assistant.

### Backups

Because most things are set up directly in Home Assistant, most of its files are backed up too: its whole config folder (without its own backups, caches and logs), with Home Assistant stopped for a moment during the nightly backup ([chapter 11](11-backups-and-restore.md)).

## Frigate

*(image: Frigate)*

Frigate is an NVR (it records the cameras) with some nice additions: object detection, license plate and face recognition, generative AI descriptions and a lot more.

It needs some hardware for that, especially a GPU, and recent versions can use an NPU too. On my server, object detection runs on the NPU built into the CPU, and the integrated GPU decodes the video. One detection usually takes around 6 ms.

The cameras sit on the isolated network, and Frigate can reach only them (plus Mosquitto, on an internal network). Nothing more: no internet.

The server publishes port 8555 for WebRTC, so live view works, two-way audio included. It works over Tailscale too: the port is published on the server's home network address, not its Tailscale address, and devices on Tailscale reach the home address through the subnet route (see [chapter 09](09-networking-and-remote-access.md)).

The recordings disk is labelled for SELinux once, instead of being relabelled on every start: its volume in the `.container` file has no `:Z` flag, and Ansible sets a permanent SELinux label for it instead. Relabelling the whole recordings disk on every start took a long time and put unnecessary load on the server.

---

## Not automated

* **Home Assistant:** almost everything lives in Home Assistant itself: integrations, automations, dashboards, and even the reverse-proxy settings (trusted proxies, IP ban). A rebuild from Ansible alone gives you an empty Home Assistant; the backup brings it all back.
* **Zigbee2MQTT:** pairing the devices. Their list is kept in its data folder, which is backed up.
* **Frigate:** its config is fully templated by Ansible, but the cameras' own settings (their users, streams and other settings) are set in each camera's web page.

---

[← Security Services](06-security-services.md) · [Contents](../README.md#docs) · [Photos & Documents →](08-photos-and-documents.md)
