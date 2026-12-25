# KPE-01 Host Loader & RP2350 Bring-up

## Clock requirement

Clock the Tiny Tapeout demo board at **40 MHz** exactly (`120 MHz / 3 = 40 MHz` on the RP2350). Do **not** use the board's default 60 MHz — KPE-01 Rev 0.4 closes at 40.10 MHz at the slow corner (60 ps setup margin). Maximum loader `sck` rate is `clk / 8` = **5.0 MHz** at 40 MHz.

## Pin mapping in configuration mode (`uio[0]` held low through reset)

| Pad | Signal | Direction (from host view) |
|---|---|---|
| `uio[0]` | `cfg_n` | output (hold `0` across reset) |
| `uio[1]` | `sck` | output (SPI mode 0, LSB first) |
| `uio[2]` | `sdi` | output (host MOSI) |
| `uio[3]` | `sdo` | input (host MISO) |
| `uio[7:4]` | unused | high-Z |

## Usage

```sh
# 1. Assemble a program
make -C ocaml
./ocaml/kpeasm programs/handover.kpe build/handover.hex

# 2. Verify framing & round-trip against the software loopback target
python3 host/kpe01_loader.py build/handover.hex --dry-run

# 3. Dump encoded wire frames (MAGIC, LOAD, COMMIT with CRC-16-CCITT)
python3 host/kpe01_loader.py build/handover.hex --dump-frames

# 4. Run host loader unit tests
python3 -m unittest host/test_host_loader.py -v
```

On the Tiny Tapeout RP2350 demo board (MicroPython):

```python
import rp2350_bringup
rp2350_bringup.bring_up("handover.hex", verify=True)
```
