#!/usr/bin/env python3
"""Move a real Home Assistant OS to Power Pilot OS in a virtual machine.

Boots an official image, sets it up like a user would, runs pp-migrate.sh,
restarts and checks that everything is still there. Then goes back to Home
Assistant OS and forward again. Needs QEMU with KVM (Linux) or HVF (macOS), ssh
and internet. Only standard Python. The guest uses QEMU's user network: it can
reach the internet, and nothing but this script can reach in. lan_filter.py keeps
it away from the devices in the network of this computer.

With --cloud-login the home also had a login for Home Assistant Cloud. That login
is made up, and lan_filter.py keeps it inside the virtual machine.
"""

import argparse
import functools
import http.server
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

import lan_filter

REPO = Path(__file__).resolve().parents[2]
HOST = "10.0.2.2"  # this computer, seen from the guest
SENSOR = "sensor.power_pilot_migration_test"
APP = "local_migration_test"
CONFIG = "/mnt/data/supervisor/homeassistant"  # the folder /config of Core
LOGIN_FILES = ".storage/cloud .cloud/production_auth.json"
CLOUD_NAMES = re.compile(r"Nabu ?Casa|(?:Home Assistant|Power Pilot) (?:Cloud|Link)\b")
# A small public image that keeps running; the app store itself is not needed
APP_CONFIG = """
name: Migration test
description: Has to survive the migration
slug: migration_test
version: "2"
image: registry
arch: [aarch64, amd64]
startup: services
boot: auto
"""
# Runs in the container of Core, that has a library for this
ASK = """
import asyncio, json, aiohttp

async def main(port, token, commands):
    url = f"http://localhost:{port}/api/websocket"
    async with aiohttp.ClientSession() as session, session.ws_connect(url, max_msg_size=0) as socket:
        await socket.receive_json()
        await socket.send_json({"type": "auth", "access_token": token})
        answers = [await socket.receive_json()]
        for number, command in enumerate(commands, 1):
            await socket.send_json({"id": number, **command})
            answers.append(await socket.receive_json())
        print(json.dumps(answers))

"""
STARTED = time.monotonic()


def log(text):
    """Print with the elapsed time."""
    print(f"[{time.monotonic() - STARTED:6.0f}s] {text}", flush=True)


def check(name, condition, detail=""):
    """Stop at the first thing that is wrong."""
    if not condition:
        raise SystemExit(f"FAILED: {name} {detail}")
    log(f"ok    {name}")


def wait_for(what, function, timeout, interval=5):
    """Call function until it returns something true."""
    end = time.monotonic() + timeout
    last = None
    while time.monotonic() < end:
        try:
            if result := function():
                return result
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as err:
            last = err
        time.sleep(interval)
    raise SystemExit(f"FAILED: no {what} after {timeout} s ({last})")


class Guest:
    """The virtual machine."""

    def __init__(self, args, work):
        self.args = args
        self.work = work
        self.process = None
        self.disk = work / "disk.qcow2"
        self.key = work / "ssh"
        subprocess.run(
            ["qemu-img", "create", "-q", "-f", "qcow2", "-F", "qcow2"]
            + ["-b", str(args.image.resolve()), str(self.disk), "32G"],
            check=True,
        )
        # HAOS copies authorized_keys from a disk with the label CONFIG
        subprocess.run(
            ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(self.key)],
            check=True,
        )
        (work / "config").mkdir()
        shutil.copy(f"{self.key}.pub", work / "config" / "authorized_keys")

    def start(self):
        """Start QEMU."""
        if self.args.arch == "aarch64":
            code = self.args.firmware or "/opt/homebrew/share/qemu/edk2-aarch64-code.fd"
            variables = self.work / "vars.fd"
            if not variables.exists():
                variables.write_bytes(bytes(os.path.getsize(code)))
            machine = [
                "qemu-system-aarch64", "-M", "virt",
                "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
                "-drive", f"if=pflash,format=raw,file={variables}",
            ]  # fmt: skip
        else:
            machine = [
                "qemu-system-x86_64", "-M", "q35",
                "-bios", str(self.args.firmware or "/usr/share/ovmf/OVMF.fd"),
            ]  # fmt: skip
        command = machine + [
            "-accel", self.args.accel,
            "-cpu", "max" if self.args.accel == "tcg" else "host", "-smp", "4", "-m", "4096",
            "-display", "none",
            "-serial", f"file:{self.work}/serial-{int(time.time())}.log",
            "-drive", f"if=none,id=disk,file={self.disk},discard=unmap",
            "-device", "virtio-blk-pci,drive=disk,bootindex=0",
            "-drive", f"if=none,id=config,format=raw,read-only=on,file.driver=vvfat,file.dir={self.work}/config,file.label=CONFIG",
            "-device", "virtio-blk-pci,drive=config",
            "-nic", "user,id=net0,ipv6=off,model=virtio-net-pci"
            f",hostfwd=tcp:127.0.0.1:{self.args.ssh_port}-:22222"
            # Core listens on 80 on a new system, on 8123 on an older one
            f",hostfwd=tcp:127.0.0.1:{self.args.web_port}-:80"
            f",hostfwd=tcp:127.0.0.1:{self.args.web_port + 1}-:8123",
        ]  # fmt: skip
        ports = (self.args.web_port + 2, self.args.web_port + 3)
        command += lan_filter.options(*ports)
        self.process = subprocess.Popen(
            command, stdout=(self.work / "qemu.log").open("ab"), stderr=subprocess.STDOUT
        )
        # The ports of this computer the guest needs: our files, and the registry
        host_ports = {self.args.http_port}
        address, _, port = (self.args.insecure_registry or "").partition(":")
        if address == HOST and port:
            host_ports.add(int(port))
        self.dropped = lan_filter.start(
            *ports, host_ports, self.process.kill, cloud=not self.args.cloud_login
        )

    def stop(self):
        """Power off without asking."""
        if self.process:
            self.process.kill()
            self.process.wait()

    def run(self, command, timeout=120, ok=True):
        """Run a command as root on the host OS and return its output."""
        if self.process.poll() is not None:
            raise SystemExit(f"FAILED: QEMU stopped, see {self.work}/qemu.log")
        result = subprocess.run(
            # Without the settings and keys of the user: with "AddKeysToAgent" every
            # run would leave its key behind, until the guest refuses that many keys
            ["ssh", "-F", "/dev/null", "-o", "IdentityAgent=none", "-o", "IdentitiesOnly=yes"]
            + ["-p", str(self.args.ssh_port), "-i", str(self.key)]
            + ["-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null"]
            + ["-o", "LogLevel=ERROR", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5"]
            + ["root@127.0.0.1", command],
            capture_output=True, text=True, timeout=timeout,
        )  # fmt: skip
        if ok and result.returncode:
            raise subprocess.SubprocessError(
                f"'{command}' -> {result.returncode}: {result.stdout}{result.stderr}"
            )
        return result.stdout + ("" if ok else result.stderr)

    def write(self, command, text):
        """Run a command with text on its input."""
        script = f"{command} << 'END_OF_TEXT'\n{text.strip()}\nEND_OF_TEXT\n"
        return self.run(script, timeout=300)

    def ha(self, command):
        """Run the CLI and return its data."""
        return json.loads(self.run(f"ha {command} --raw-json --no-progress"))["data"]

    def os_release(self):
        """Return /etc/os-release."""
        lines = self.run("cat /etc/os-release").splitlines()
        return {k: v.strip('"') for k, _, v in (line.partition("=") for line in lines)}

    def first_core(self, version):
        """Let the Supervisor install this Core, not the newest of today.

        It downloads the version in its own file again when that is missing.
        """

        def newest():
            supervisor = self.ha("supervisor info")
            return supervisor["version_latest"] and not supervisor["update_available"]

        wait_for("newest Supervisor", newest, 1200)
        log(f"installing Core {version}")
        self.run("systemctl stop haos-supervisor", timeout=500)
        self.run(
            # Its own Core may be there already, or half of it
            f"docker rm -f homeassistant; rm -rf {CONFIG} && mkdir {CONFIG} && "
            "cd /mnt/data/supervisor && "
            f"jq 'del(.refresh_token) | .version = \"{version}\"' homeassistant.json > new.json && "
            "mv new.json homeassistant.json && systemctl start haos-supervisor"
        )

    def ask(self, core, *commands):
        """Send websocket commands to Core and return the results."""
        arguments = json.dumps([self.ha("core info")["port"], core.token, commands])
        script = f"{ASK}\nasyncio.run(main(*json.loads({arguments!r})))"
        output = self.write("docker exec -i homeassistant python3 -P -", script)
        answers = json.loads(output)[1:]
        for command, answer in zip(commands, answers):
            check(f"answer to {command['type']}", answer["success"], answer)
        return [answer["result"] for answer in answers]

    def core_url(self, core):
        """Return the address of Core on this computer."""
        return f"http://127.0.0.1:{self.args.web_port + (core['port'] != 80)}"

    def reboot(self, command="ha host reboot"):
        """Restart and wait for the login."""
        boot_id = "cat /proc/sys/kernel/random/boot_id"
        before = self.run(boot_id)
        log(f"restarting: {command}")
        try:
            self.run(command, timeout=60, ok=False)
        except subprocess.TimeoutExpired:
            pass
        wait_for("restart", lambda: self.run(boot_id, timeout=15) != before, 600)

    def wait_ready(self, timeout=900):
        """Wait until the Supervisor and Core both run and nothing is moving."""

        def ready():
            supervisor = self.ha("supervisor info")
            core = self.ha("core info")
            if (
                core["version"] in (None, "landingpage")
                # After going back the Supervisor is newer than the official one
                or supervisor["update_available"]
            ):
                return None
            if self.run("docker inspect -f '{{.State.Status}}' homeassistant").strip() != "running":
                return None
            urllib.request.urlopen(f"{self.core_url(core)}/manifest.json", timeout=5)
            return {"supervisor": supervisor, "core": core}

        return wait_for("running Core", ready, timeout, 10)


class Core:
    """Home Assistant Core over HTTP."""

    def __init__(self, url):
        self.url = url
        self.token = None
        self.refresh = None

    def call(self, path, data=None, form=False):
        """Send a request, a POST when there is data."""
        headers = {}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        body = None
        if form:
            body = urllib.parse.urlencode(data).encode()
        elif data is not None:
            body = json.dumps(data).encode()
            headers["Content-Type"] = "application/json"
        request = urllib.request.Request(self.url + path, body, headers)
        with urllib.request.urlopen(request, timeout=60) as response:
            return json.loads(response.read() or b"null")

    def login(self):
        """Get a new access token. Works only if the user still exists."""
        self.token = None
        result = self.call(
            "/auth/token",
            {"grant_type": "refresh_token", "refresh_token": self.refresh, "client_id": self.url},
            form=True,
        )
        self.token = result["access_token"]

    def onboard(self):
        """Do the first-start wizard."""
        user = {"client_id": self.url, "name": "Test", "username": "test"}
        user |= {"password": os.urandom(12).hex(), "language": "nl"}
        code = self.call("/api/onboarding/users", user)["auth_code"]
        tokens = self.call(
            "/auth/token",
            {"grant_type": "authorization_code", "code": code, "client_id": self.url},
            form=True,
        )
        self.token, self.refresh = tokens["access_token"], tokens["refresh_token"]
        self.call("/api/onboarding/core_config", {})
        self.call("/api/onboarding/analytics", {})
        self.call(
            "/api/onboarding/integration", {"client_id": self.url, "redirect_uri": self.url}
        )

    def entries(self):
        """Return the ids of all integrations."""
        entries = self.call("/api/config/config_entries/entry")
        return {entry["entry_id"]: entry["domain"] for entry in entries}

    def history(self, since):
        """Return the recorded values of the test sensor."""
        query = urllib.parse.urlencode({"filter_entity_id": SENSOR, "minimal_response": ""})
        result = self.call(f"/api/history/period/{urllib.parse.quote(since)}?{query}")
        return [state["state"] for state in result[0]] if result else []


def serve(directory, port):
    """Serve the bundle, the CA and the version file to the guest."""

    class Handler(http.server.SimpleHTTPRequestHandler):
        def log_message(self, format, *args):  # noqa: A002
            with (directory.parent / "http.log").open("a") as file:
                file.write(f"{time.time():.0f} {format % args}\n")

    handler = functools.partial(Handler, directory=str(directory))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()


def trust(guest):
    """Trust the CA of a firewall that inspects TLS, until the next restart."""
    if not guest.args.extra_ca:
        return
    guest.write(
        "cp -R /etc/ssl /run/ssl-test && mount -o bind /run/ssl-test /etc/ssl && "
        "cat >> /etc/ssl/certs/ca-certificates.crt",
        guest.args.extra_ca.read_text(),
    )
    guest.run("systemctl restart docker", timeout=300)


def allow_registry(guest, registry):
    """Let Docker on the official OS use a local registry without TLS."""
    guest.run(
        "rm -rf /run/docker-test && cp -R /etc/docker /run/docker-test && "
        f"jq '.[\"insecure-registries\"] = [\"{registry}\"]' /etc/docker/daemon.json > /run/docker-test/daemon.json && "
        "mount -o bind /run/docker-test /etc/docker && systemctl reload docker"
    )


def add_cloud_login(guest, core, image):
    """Give the home a made-up login for Home Assistant Cloud and stop Core.

    The official Core must never run with it: it would try to log in. And if it
    does, lan_filter.py keeps that inside. Returns what must stay the same.
    """
    # Or every name the filter stops is asked again, at a DNS server it stops too
    guest.run("ha dns options --fallback=false --no-progress")
    lookup = "docker exec homeassistant python3 -c 'import socket; socket.getaddrinfo(\"{}\", 443)' 2>&1"
    wait_for("DNS", lambda: guest.run(lookup.format("version.home-assistant.io")) == "", 120)
    for name in ("cloud.nabucasa.com", "cognito-idp.us-east-1.amazonaws.com"):
        check(f"{name} can't be reached", "gaierror" in guest.run(lookup.format(name), ok=False))
    check("because the filter stops it", guest.dropped[lan_filter.CLOUD_NAME])

    guest.ask(
        core,
        {
            "type": "backup/config/update",
            "agents": {"cloud.cloud": {"protected": True}},
            "create_backup": {"agent_ids": ["cloud.cloud"], "password": "made-up"},
            "automatic_backups_configured": True,
        }
    )
    guest.run("ha core stop --no-progress", timeout=300)
    check("Core has stopped", not core_runs(guest))
    guest.dropped[lan_filter.CLOUD_NAME] = 0  # what counts is who asks from now on
    guest.write(
        f"docker run --rm -i --network none -v {CONFIG}:/config --entrypoint python3 {image} -P -",
        (Path(__file__).parent / "cloud_login.py").read_text(),
    )
    return login_files(guest)


def core_runs(guest):
    """Return if the container of Core runs."""
    return "true" in guest.run("docker inspect -f '{{.State.Running}}' homeassistant", ok=False)


def check_retry(guest):
    """A Supervisor that does not start is tried again after systemd gave up."""
    script = "/usr/sbin/haos-supervisor"
    settings = "/run/systemd/system/power-pilot-retry.service.d"
    guest.write(f"mkdir -p {settings} && cat > {settings}/test.conf", "[Service]\nEnvironment=WAIT=60")
    guest.run(
        f"systemctl daemon-reload && mount -o bind /bin/false {script} && docker stop hassio_supervisor",
        timeout=500,
    )

    def state(unit):
        return guest.run(f"systemctl is-active {unit}", ok=False).strip()

    # The five starts take less than the 60 seconds, that count from the first one
    wait_for("end of the starts", lambda: state("haos-supervisor") == "failed", 120, 1)
    check("Core runs without the Supervisor", core_runs(guest))
    guest.run(f"umount {script}")
    check("nothing starts the Supervisor yet", state("haos-supervisor") == "failed")
    wait_for("next try", lambda: state("haos-supervisor") == "active", 120, 1)
    guest.run(f"rm -r {settings} && systemctl daemon-reload")
    guest.wait_ready()
    check("a Supervisor that did not start is tried again", True)


def login_files(guest):
    """Return the files of the login, that stay for a way back."""
    return guest.run(f"cd {CONFIG} && sha256sum {LOGIN_FILES}")


def check_cloud_login(guest, core, files):
    """Nothing is left of the login except its files, and nothing uses it."""

    def cleaned():
        return "cloud" not in core.entries().values()

    wait_for("clean-up after Home Assistant Cloud", cleaned, 120)
    time.sleep(10)  # its last steps
    entries, users, voice, backup, repairs = guest.ask(
        core,
        {"type": "config_entries/get"},
        {"type": "config/auth/list"},
        {"type": "assist_pipeline/pipeline/list"},
        {"type": "backup/config/info"},
        {"type": "repairs/list_issues"},
    )
    found = CLOUD_NAMES.findall(json.dumps([entries, users, voice]))
    check("no name of the cloud service", not found, found)
    preferred = next(p for p in voice["pipelines"] if p["id"] == voice["preferred_pipeline"])
    check(
        "the preferred voice assistant is the same one, without speech of the cloud",
        "cloud" in preferred["id"] and not preferred["stt_engine"] and not preferred["tts_engine"],
        preferred,
    )
    config = backup["config"]
    agents = config["create_backup"]["agent_ids"]
    check("backups go to this device", [a.endswith(".local") for a in agents] == [True], agents)
    check("and never to the cloud", "cloud.cloud" not in config["agents"], config["agents"])
    issues = [i["issue_id"] for i in repairs["issues"] if i["domain"] == "power_pilot"]
    check("a notice tells about the backups", "backup_moved_to_device" in issues, issues)
    check("the files of the login are the same", login_files(guest) == files)
    asked = guest.dropped[lan_filter.CLOUD_NAME]
    check("nothing asked for Home Assistant Cloud", not asked, asked)


def main():
    """Run the test."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", type=Path, required=True, help="official HAOS .qcow2")
    parser.add_argument("--bundle", type=Path, required=True, help="Power Pilot OS .raucb")
    parser.add_argument("--ca", type=Path, required=True, help="CA that signed the bundle")
    parser.add_argument("--version-file", type=Path, required=True, help="Power Pilot stable.json")
    parser.add_argument("--version", required=True, help="version of the bundle")
    parser.add_argument("--arch", choices=["x86_64", "aarch64"], default="x86_64")
    parser.add_argument("--work", type=Path, required=True, help="empty directory for this run")
    parser.add_argument("--cloud-login", action="store_true", help="the home had a login for Home Assistant Cloud")
    parser.add_argument("--insecure-registry", help="registry without TLS, for example 10.0.2.2:5055")
    parser.add_argument("--extra-ca", type=Path, help="CA of a firewall that inspects TLS on this network")
    parser.add_argument("--accel", default="hvf" if sys.platform == "darwin" else "kvm")
    parser.add_argument("--firmware", type=Path, help="UEFI firmware, if it is not in the usual place")
    parser.add_argument("--http-port", type=int, default=8055)
    parser.add_argument("--ssh-port", type=int, default=22255)
    parser.add_argument("--web-port", type=int, default=18155)
    parser.add_argument("--keep", action="store_true", help="leave the machine running at the end")
    args = parser.parse_args()

    work = args.work.resolve()
    www = work / "www"
    www.mkdir(parents=True)
    versions = json.loads(args.version_file.read_text())
    os.link(args.bundle, www / args.bundle.name)
    shutil.copy(args.ca, www / "power-pilot-os-ca.pem")
    shutil.copy(args.version_file, www / "stable.json")
    # Not our own list: this test is about the OS, and the first Core below can be on it
    (www / "power-pilot.json").write_text('{"withdrawn": {"core": [], "os": []}}')
    shutil.copy(REPO / "migrate" / "pp-migrate.sh", www)
    serve(www, args.http_port)
    fingerprint = (
        subprocess.run(
            ["openssl", "x509", "-in", str(args.ca), "-noout", "-fingerprint", "-sha256"],
            check=True, capture_output=True, text=True,
        )  # fmt: skip
        .stdout.strip().split("=")[1].replace(":", "").lower()
    )  # fmt: skip

    guest = Guest(args, work)
    try:
        # ---- An ordinary Home Assistant OS -----------------------------------
        log("starting the official Home Assistant OS")
        guest.start()
        wait_for("login", lambda: guest.run("echo up"), 300)
        release = guest.os_release()
        check(f"runs {release['PRETTY_NAME']}", release["NAME"] == "Home Assistant OS")
        trust(guest)
        # Home Assistant may be ahead of us. A user then has to wait, and
        # pp-migrate.sh says so. A release of ours must not wait for that, so
        # start with our version. Home Assistant has no fourth number.
        ours = versions["homeassistant"][release["SUPERVISOR_MACHINE"]]
        ours = ".".join(ours.split(".")[:3])
        guest.first_core(ours)
        state = guest.wait_ready(1200)
        log(f"Core {state['core']['version']}, Supervisor {state['supervisor']['version']}")
        core = Core(guest.core_url(state["core"]))
        installed = state["core"]["version"]
        check(f"starts with Core {ours}", installed == ours, installed)

        since = time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime(time.time() - 60))
        core.onboard()
        for value in range(1, 6):
            core.call(f"/api/states/{SENSOR}", {"state": str(value)})
            time.sleep(1)
        folder = "/mnt/data/supervisor/apps/local/migration_test"
        guest.write(f"mkdir -p {folder} && cat > {folder}/config.yaml", APP_CONFIG)
        guest.run("ha store reload --no-progress", timeout=300)
        guest.run(f"ha apps install {APP} --no-progress", timeout=600)
        guest.run(f"ha apps start {APP} --no-progress", timeout=300)
        time.sleep(20)  # the recorder writes every few seconds, integrations settle
        entries = core.entries()
        check("history recorded", core.history(since)[:5] == list("12345"))
        log(f"{len(entries)} integrations: {', '.join(sorted(entries.values()))}")
        if args.cloud_login:
            login = add_cloud_login(guest, core, f"{state['core']['image']}:{installed}")

        # ---- Migrate ---------------------------------------------------------
        web = f"http://{HOST}:{args.http_port}"
        guest.run(f"curl -fsS -o /mnt/data/pp-migrate.sh {web}/pp-migrate.sh")
        output = guest.run(
            f"curl -fsS -o /mnt/data/b.raucb {web}/{args.bundle.name}; rauc install /mnt/data/b.raucb; "
            "echo exit=$?; rm /mnt/data/b.raucb", 300, ok=False,
        )  # fmt: skip
        check("official OS refuses our bundle by itself", "exit=0" not in output and "signature" in output, output)

        options = ""
        if args.insecure_registry:
            allow_registry(guest, args.insecure_registry)
            options = "PP_MANIFEST_OPTIONS=--insecure"
        migrate = (
            f"PP_RELEASE_URL={web} PP_VERSION_URL={web}/stable.json PP_VERSION={args.version} "
            f"PP_CA_SHA256={fingerprint} {options} sh /mnt/data/pp-migrate.sh"
        )
        print(guest.run(f"{migrate} --check"))
        print(guest.run(f"{migrate} --yes", timeout=1200))
        check("keyring of the running system is back", "power-pilot" not in guest.run("mount"))
        if args.cloud_login:
            check("the official Core did not run with the login", not core_runs(guest))
        guest.reboot()

        # ---- Power Pilot OS --------------------------------------------------
        def is_power_pilot(first):
            release = guest.os_release()
            check(f"runs {release['PRETTY_NAME']}", release["NAME"] == "Power Pilot OS")
            check("version", release["VERSION_ID"] == args.version)
            state = guest.wait_ready()
            log(f"Core {state['core']['version']}, Supervisor {state['supervisor']['version']}")
            image = versions["images"]["core"].replace("{machine}", release["SUPERVISOR_MACHINE"])
            check("Core is ours", state["core"]["image"] == image, state["core"]["image"])
            check("same Core version", state["core"]["version"] == installed)
            container = guest.run("docker inspect -f '{{.Config.Image}}' homeassistant").strip()
            check("our Core is what runs", container.startswith(image), container)
            environment = guest.run("docker inspect -f '{{.Config.Env}}' hassio_supervisor")
            check("Supervisor has our version URL", release["SUPERVISOR_VERSION_URL"] in environment)
            resolution = guest.ha("resolution info")
            check("healthy", not resolution["unhealthy"], resolution["unhealthy"])
            check(
                "unsupported only because of the version URL",
                set(resolution["unsupported"]) <= {"custom_update_source"},
                resolution["unsupported"],
            )
            same_home()
            check("app still runs", guest.ha(f"apps info {APP}")["state"] == "started")
            if first:
                core.call(f"/api/states/{SENSOR}", {"state": "6"})
                time.sleep(15)
                check("new history is recorded", "6" in core.history(since))

        def same_home():
            name = guest.ha("host info")["hostname"]
            check("the address is the same", name == "homeassistant", name)
            wait_for("login of the old user", lambda: core.login() or True, 300)
            wait_for("integrations", lambda: entries.items() <= core.entries().items(), 120)
            check("user and integrations are the same", True)
            wait_for("old history", lambda: core.history(since)[:5] == list("12345"), 120)
            check("old history is there", True)

        def adopt_log():
            journal = guest.run("journalctl -b -u power-pilot-adopt --no-pager -o cat")
            check("power-pilot-adopt has run", "Finished" in journal, journal)
            return [line for line in journal.splitlines() if line.startswith("[")]

        is_power_pilot(first=True)
        print("\n".join(adopt_log()))
        if args.cloud_login:
            check_cloud_login(guest, core, login)
        guest.reboot("ha host reboot")
        is_power_pilot(first=False)
        lines = adopt_log()
        check("second start: nothing left to adopt", not lines, lines)
        check_retry(guest)
        if args.cloud_login:
            check_cloud_login(guest, core, login)
            # Going back, the official Core would try to log in with them
            guest.run(f"cd {CONFIG} && rm {LOGIN_FILES}")

        # ---- And back --------------------------------------------------------
        guest.reboot("ha os boot-slot other")
        release = guest.os_release()
        check(f"runs {release['PRETTY_NAME']} again", release["NAME"] == "Home Assistant OS")
        trust(guest)
        state = wait_for(
            "official Core",
            lambda: (s := guest.wait_ready()) and "home-assistant" in s["core"]["image"] and s,
            600,
        )
        check("same Core version", state["core"]["version"] == installed)
        same_home()

        guest.reboot("ha os boot-slot other")
        is_power_pilot(first=False)
        kept = ", ".join(f"{name} ({count}x)" for name, count in guest.dropped.most_common(8))
        log(f"kept inside the virtual machine: {kept}")
        log("ALL PASSED")
        if args.keep:
            print(f"ssh -p {args.ssh_port} -i {guest.key} root@127.0.0.1")
            guest.process.wait()
    finally:
        guest.stop()


if __name__ == "__main__":
    main()
