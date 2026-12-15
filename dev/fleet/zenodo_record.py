#!/usr/bin/env python3
"""Bring the Zenodo record of a data package in line with its .zenodo.json.

  python3 zenodo_record.py <package dir> [<package dir> ...]           print the changes
  python3 zenodo_record.py --apply <package dir> [<package dir> ...]   make them

Zenodo reads .zenodo.json only at a GitHub release, and a data package gets no
release for metadata alone. This script edits the published record in place:
no new version, no new DOI. It changes only

  - the resource type, to Dataset
  - related identifiers of .zenodo.json the record lacks (website, articles)
  - ORCID iDs of creators the record lists without one
  - keywords, when the record has none
  - the community, as a request for inclusion

Title, description, creators, licence, version and files stay as they are.
The record is the one of the `doi:` line in CITATION.cff; a concept DOI leads
to its latest version. Without --apply nothing is sent but GET requests.

The token is read from ~/.config/zenodo/token (scopes deposit:write and
deposit:actions) and is needed for --apply only.
"""
import json
import pathlib
import re
import sys
import urllib.error
import urllib.request

API = "https://zenodo.org/api"
ACCEPT = "application/vnd.inveniordm.v1+json"
TOKEN_FILE = pathlib.Path.home() / ".config/zenodo/token"


def call(method, url, body=None, token=None, fail=True):
    headers = {"Accept": ACCEPT, "User-Agent": "washr-fleet-zenodo-record"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req) as res:
            text = res.read().decode()
    except urllib.error.HTTPError as err:
        if not fail:
            return None
        raise RuntimeError(f"{method} {url}: {err.code} {err.read().decode()[:1000]}")
    return json.loads(text) if text else {}


def record_for(doi, token=None):
    rid = doi.rsplit(".", 1)[-1]
    rec = call("GET", f"{API}/records/{rid}", token=token, fail=False)
    if rec is None or "metadata" not in rec:
        hits = call("GET", f"{API}/records?q=parent.id:{rid}&sort=newest&size=1", token=token)
        found = hits.get("hits", {}).get("hits", [])
        if not found:
            raise RuntimeError(f"no record for {doi}")
        rec = found[0]
    if not rec.get("versions", {}).get("is_latest", True):
        rec = call("GET", f"{API}/records/{rec['id']}/versions/latest", token=token)
    return rec


def norm(identifier):
    x = re.sub(r"^https?://(dx\.)?doi\.org/", "", identifier.strip(), flags=re.I)
    return x.rstrip("/").lower()


def plan(meta, wanted):
    """Return (new metadata, list of change lines, community slugs)."""
    new = json.loads(json.dumps(meta))
    changes = []

    have_type = meta.get("resource_type", {}).get("id")
    want_type = wanted.get("upload_type")
    if want_type == "dataset" and have_type != "dataset":
        new["resource_type"] = {"id": "dataset"}
        changes.append(f"resource type: {have_type} -> dataset")

    related = new.setdefault("related_identifiers", [])
    have = [norm(r["identifier"]) for r in related]
    for r in wanted.get("related_identifiers", []):
        key = norm(r["identifier"])
        # the record of a release links the repository at its tag already
        if any(h == key or h.startswith(key + "/tree/") for h in have):
            continue
        entry = {
            "identifier": r["identifier"],
            "scheme": "url" if r["identifier"].lower().startswith("http") else "doi",
            "relation_type": {"id": r["relation"].lower()},
        }
        if r.get("resource_type"):
            entry["resource_type"] = {"id": r["resource_type"]}
        related.append(entry)
        have.append(key)
        changes.append(f"related identifier: + {r['relation']} {r['identifier']}")
    if not related:
        del new["related_identifiers"]

    orcid = {c["name"]: c["orcid"] for c in wanted.get("creators", []) if c.get("orcid")}
    for c in new.get("creators", []):
        person = c.get("person_or_org", {})
        ids = person.setdefault("identifiers", [])
        if person.get("name") in orcid and not any(i.get("scheme") == "orcid" for i in ids):
            ids.append({"identifier": orcid[person["name"]], "scheme": "orcid"})
            changes.append(f"ORCID iD: + {person['name']}")
        if not ids:
            del person["identifiers"]

    if wanted.get("keywords") and not meta.get("subjects"):
        new["subjects"] = [{"subject": k} for k in wanted["keywords"]]
        changes.append("keywords: + " + ", ".join(wanted["keywords"]))

    return new, changes, [c["identifier"] for c in wanted.get("communities", [])]


def strip_titles(node):
    """A draft takes vocabulary entries by id; the titles of a read are dropped."""
    if isinstance(node, dict):
        if "id" in node and "title" in node and isinstance(node["title"], dict):
            return {"id": node["id"]}
        return {k: strip_titles(v) for k, v in node.items()}
    if isinstance(node, list):
        return [strip_titles(v) for v in node]
    return node


def one(path, apply, token):
    path = pathlib.Path(path)
    name = path.resolve().name
    zj = path / ".zenodo.json"
    cff = path / "CITATION.cff"
    if not zj.exists() or not cff.exists():
        print(f"{name}: no .zenodo.json or no CITATION.cff, left out")
        return
    wanted = json.loads(zj.read_text())
    doi = re.search(r"(?m)^doi:\s*['\"]?(10\.5281/zenodo\.\d+)", cff.read_text())
    if not doi:
        print(f"{name}: no Zenodo DOI in CITATION.cff, left out")
        return
    rec = record_for(doi.group(1), token)
    rid = rec["id"]
    meta, changes, communities = plan(rec["metadata"], wanted)
    in_already = {c.get("slug") for c in rec.get("parent", {}).get("communities", {}).get("entries", [])}
    ask = [c for c in communities if c not in in_already]
    owner = rec.get("parent", {}).get("access", {}).get("owned_by", {}).get("user")
    print(f"{name}: record {rid}, version {rec['metadata'].get('version')}, DOI {rec['pids']['doi']['identifier']}, owner {owner}")
    for line in changes:
        print("  " + line)
    for c in ask:
        print(f"  community: request inclusion in {c}")
    if not changes and not ask:
        print("  nothing to change")
    if not apply or (not changes and not ask):
        return

    before = (rec["metadata"].get("version"), rec["pids"]["doi"]["identifier"],
              rec["parent"]["pids"]["doi"]["identifier"])
    if changes:
        draft = call("POST", f"{API}/records/{rid}/draft", token=token)
        draft["metadata"] = strip_titles(meta)
        body = {k: draft[k] for k in ("access", "files", "metadata", "custom_fields", "pids") if k in draft}
        saved = call("PUT", f"{API}/records/{rid}/draft", body=body, token=token)
        if saved.get("errors"):
            call("DELETE", f"{API}/records/{rid}/draft", token=token)
            raise RuntimeError(f"{name}: draft not valid, discarded: {saved['errors']}")
        call("POST", f"{API}/records/{rid}/draft/actions/publish", token=token)
    for c in ask:
        call("POST", f"{API}/records/{rid}/communities", body={"communities": [{"id": c}]}, token=token)
    now = call("GET", f"{API}/records/{rid}", token=token)
    after = (now["metadata"].get("version"), now["pids"]["doi"]["identifier"],
             now["parent"]["pids"]["doi"]["identifier"])
    state = "version and DOIs unchanged" if before == after else f"CHANGED {before} -> {after}"
    print(f"  done: type {now['metadata']['resource_type']['id']}, {state}")


if __name__ == "__main__":
    args = sys.argv[1:]
    apply = "--apply" in args
    dirs = [a for a in args if a != "--apply"]
    if not dirs:
        sys.exit(__doc__)
    token = TOKEN_FILE.read_text().strip() if apply else None
    for d in dirs:
        try:
            one(d, apply, token)
        except RuntimeError as err:
            print(f"{pathlib.Path(d).resolve().name}: {err}")
