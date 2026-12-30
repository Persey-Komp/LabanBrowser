# Browser.HC: a text-mode web browser for Shrine

A small browser written in HolyC for [Shrine](https://github.com/minexew/Shrine), a TempleOS-based OS. It is aimed at early and retro-friendly sites such as `theoldnet.com` and `oldavista.com`.

**Status:** early draft. In Shrine 5.05, pages, links and GIF images load through the proxy. Forms and stylesheets are unconfirmed. The network can stop working after many connections until Shrine is rebooted.

## Requirements

- Shrine installed to a virtual disk
- A virtual **AMD PCnet** network card (other cards, such as `e1000`, will not work)
- For file transfer: a virtual serial port, Python 3 on the host and `mfa.py` from the Shrine repository

## VM setup (libvirt / virt-manager)

Power the VM off, then run:

```bash
virsh -c qemu:///system edit Shrine
```

Set the network card model:

```xml
<interface type='network'>
  <source network='default'/>
  <model type='pcnet'/>
</interface>
```

Set the serial port (replace any existing `<serial>` and `<console>` blocks):

```xml
<serial type='tcp'>
  <source mode='bind' host='127.0.0.1' service='7770'/>
  <protocol type='raw'/>
  <target port='0'/>
</serial>
```

libvirt adds a matching `<console>` block and some other details by itself. That is normal. Use `virsh edit`, not a direct edit of the files in `/etc/libvirt/qemu`.

Start the VM with `virsh -c qemu:///system start Shrine`. During boot you should see `Obtained IP address`.

## Installing

1. In Shrine (Lambda Shell), start the file receiver:

   ```
   ::/Apps/Mfa
   ```

2. On the host, from a folder containing `mfa.py` and `Browser.HC`:

   ```bash
   python3 mfa.py put '~/Browser.HC' Browser.HC
   ```

3. When the VM shows `Wrote`, press **Esc**.

## HTTPS proxy

Before browsing, run this on the host and leave it open:

```bash
python3 proxy.py
```

It listens on `192.168.122.1:8080` (libvirt's default NAT network). To browse without it, set `BR_PROXY` to `FALSE` in `Browser.HC`.

## Running

Enter these one at a time. The first compiles the browser and is needed once after each boot.

```
~/Browser
```

```
Browser
```

`Browser` opens TheOldNet. To start elsewhere, type `Browser oldavista.com`. Lambda Shell needs no `#include` or semicolons.

## Controls

Type at the `>` prompt and press Enter.

| Input | Action |
|---|---|
| link number | Follow that link (clicking `[n]` also works) |
| empty line | Next screen |
| `u` | Up one screen |
| `b` | Back one page |
| `r` | Reload |
| `i` | Turn images off or on (then `r`) |
| address | Open it |
| `q` | Quit |

**Forms:** select the number after `Submit text:`, then type at the `Text to send:` prompt.

## What it supports

- **HTTP:** plain HTTP/1.0 with redirects. HTTPS sites work through `proxy.py`, which sends pages to the VM unencrypted.
- **HTML:** headings, paragraphs, lists, preformatted text, links, frames (as links) and GET forms
- **CSS:** linked, `<style>` and inline styles; tag, class and ID selectors; text and background color, centering, underline and hiding
- **Images:** GIF only (first frame, with transparency), in 16 colors

## Limitations

- No HTTPS inside the VM, no JavaScript, cookies or POST forms
- No JPEG, PNG or BMP (alt text is shown)
- No fonts, margins, floats or descendant selectors such as `div p`
- Forms prompt for the first text box only
- No network timeout, so a stalled server can freeze the browser
- Per page: 1 MB per download, 4000 lines, 600 links, 64 different images, 200 CSS rules

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Connection refused` from `mfa.py` | Check the serial port settings, then fully power off and start the VM |
| `Command error: python3 mfa.py ...` | Run the whole command on one line at the host shell |
| `function not found` | Remove the semicolon |
| `#include` does nothing | Lambda Shell ignores it; type the path alone |
| `Failed to initialize Snail` | Change the network card to `pcnet`. `snail.py` is not needed |

## Note for developers

Shrine loads included source as a DolDoc document. A `$` that must reach the running program has to be written as `$$` in the source.
