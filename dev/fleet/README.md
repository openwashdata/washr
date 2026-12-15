# Metadata pass over the published data packages

Scripts of the pass that brings the metadata of washr 1.3.x to the published openwashdata packages (December 2026). They are kept here because the scripts of the two site passes of 2026 were lost with the session that wrote them.

- `pass.R`: one package. Writes keywords, coverage and confirmed source article DOIs where the field is empty, runs `update_description()`, `update_citation(build = FALSE)`, `update_metadata()` and `update_website()`, adds the sentence that links `metadata.jsonld` to the README, and compares `check_publication_readiness()` before and after. It sets a package aside when the version, the date or a data file changed, or when an item fails that passed before.
- `pass.sh`: fresh clone, `pass.R`, summary. It commits and pushes nothing.
- `zenodo_record.py`: brings the Zenodo record of a package in line with its `.zenodo.json` (resource type Dataset, website and source articles as related identifiers, ORCID iDs, keywords, the community) by an edit of the published record, with no new version and no new DOI. It prints the changes and makes them only with `--apply`.
- `inputs.csv`: the values for the fields, drafted from each package and confirmed on 15 December 2026.

No version changes and no release follows from the pass: the version of a data package follows its data.
