"""Add a made-up login for Home Assistant Cloud to a stopped Home Assistant.

migration_test.py runs this in a container of the official Core, on its folder
/config, after "backup/config/update" chose the cloud for backups. It gives the
home what a real login leaves behind. The formats are those that Core wrote
itself. The same is in tests/boot/seed.py of power-pilot-core.
"""

from copy import deepcopy
import json
from pathlib import Path

CONFIG = Path("/config")
STORAGE = CONFIG / ".storage"
ENTRY = "01CLOUD0000000000000000000"
USER = "c10d" * 8


def load(name):
    """Read a storage file."""
    return json.loads((STORAGE / name).read_text())


def save(name, data):
    """Write a storage file."""
    (STORAGE / name).write_text(json.dumps(data, indent=2))


store = load("core.config_entries")
entries = store["data"]["entries"]
entry = deepcopy(next(entry for entry in entries if entry["domain"] == "sun"))
entry.update(domain="cloud", title="Home Assistant Cloud", entry_id=ENTRY, source="system")
entry.update(data={}, options={}, unique_id=None, version=1, minor_version=1)
entries.append(entry)
save("core.config_entries", store)

store = load("core.entity_registry")
entities = store["data"]["entities"]
template = next(entity for entity in entities if entity["platform"] == "sun")
for kind, unique_id in (("stt", "cloud-speech-to-text"), ("tts", "cloud-text-to-speech")):
    entity = deepcopy(template)
    entity.update(
        id=(unique_id.encode().hex() * 2)[:32],
        entity_id=f"{kind}.home_assistant_cloud",
        unique_id=unique_id,
        platform="cloud",
        config_entry_id=ENTRY,
        device_id=None,
        original_name="Home Assistant Cloud",
    )
    entities.append(entity)
save("core.entity_registry", store)

# The voice assistant that a login makes, and prefers
store = load("assist_pipeline.pipelines")
pipeline = deepcopy(store["data"]["items"][0])
pipeline.update(
    id="01cloudpipeline00000000000",
    name="Home Assistant Cloud",
    language="nl",
    stt_engine="stt.home_assistant_cloud",
    stt_language="nl-BE",
    tts_engine="tts.home_assistant_cloud",
    tts_language="nl-BE",
    tts_voice="DenaNeural",
)
store["data"]["items"].append(pipeline)
store["data"]["preferred_item"] = pipeline["id"]
save("assist_pipeline.pipelines", store)

store = load("auth")
user = deepcopy(store["data"]["users"][0])
user.update(id=USER, name="Home Assistant Cloud", system_generated=True, is_owner=False)
store["data"]["users"].append(user)
save("auth", store)

cloud = {"username": "test@example.invalid", "cloud_user": USER}
save("cloud", {"version": 1, "minor_version": 4, "key": "cloud", "data": cloud})
(CONFIG / ".cloud").mkdir(exist_ok=True)
tokens = {"id_token": "made-up", "access_token": "made-up", "refresh_token": "made-up"}
(CONFIG / ".cloud" / "production_auth.json").write_text(json.dumps(tokens))
