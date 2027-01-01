extends RefCounted

## Where this game's own files are, wherever this copy of it lives.
## A delivered pack mounts at `res://gs_cloud/<id>/<version>/`, so an absolute `res://` reference to its OWN files resolves against the HOST root; the root here is this script's directory minus `game/`.
## Paths held from here are a `static var`, not a `const`, which folds at parse time: `load(PhPaths.rebase("res://textures/deck.png"))`.

const _SELF := preload("ph_paths.gd")

## One of zee's models, to tell whether a place holds them.
const ZEE_PROBE := "assets/low-poly-guns/battle_rifle.glb"


## This game's content root: `res://` built in, the mount prefix delivered.
# hot-script: rules runs once at load or setup. Per-tick work here: WRITE IT IN RUST.
static func root() -> String:
	# Through [Resource], because a const-preloaded script is typed as its own class and
	# `resource_path` is not reachable on that — "Cannot find member resource_path in
	# base res://…". The cast costs nothing and is the only spelling that compiles.
	var here: Resource = _SELF
	return here.resource_path.get_base_dir().get_base_dir()


## Moves one `res://` path onto [method root]; anything else comes back untouched, so it is safe around a possibly absolute or `user://` value.
## Format specifiers survive, since only the prefix is replaced: `rebase("res://textures/%s.png") % name` works.
static func rebase(path: String) -> String:
	return rebase_onto(path, root())


## [method rebase], against a root given rather than discovered.
## So the mounted case can be TESTED from a build: built in, [method root] is `res://` and every property that matters only in a pack is a tautology.
## A suite asserting them passed (101, 0 failed) with the bug put back; a check that cannot fail needs a real mount prefix.
static func rebase_onto(path: String, here: String) -> String:  # hot-script: rules runs once at load or setup. Per-tick work here: WRITE IT IN RUST.
	if not path.begins_with("res://"):
		return path

		# Idempotent: the publisher rewrites `res://` strings in a `.tscn`, `.tres` and `.import` onto the mount prefix but not those in a `.gd`.
		# So a game holds both kinds, and rebasing an already rewritten path doubles the prefix into a load that fails with a path long enough to hide it.
		# Built in, [param here] is `res://`, so this returns its argument unchanged. Other delivery forms: ../gs-server-deploy/docs/delivery-constraint.md.
	if path.begins_with(here):
		return path

	return here.path_join(path.substr(6))


## Where zee's models are for [code]ZeeModelCache.set_asset_root[/code]: this game's own `assets/` when they are in the build
## (a checkout, a native build), else the zee pack's mount, which carries the same files. The published pack leaves its copy
## out (.github/workflows/release.yml `pack-exclude-dirs`): every player downloaded those ~113 MB twice, once in each pack.
static func art_root() -> String:
	return art_root_in(root(), "res://gs_cloud/gamemann/zee-gs-weapons")


## [method art_root], with both places given, so a test can point it at a mount of its own.
static func art_root_in(own: String, mounts: String) -> String:
	if ResourceLoader.exists(own.path_join(ZEE_PROBE)):
		return own
	var best := ""
	for version in DirAccess.get_directories_at(mounts):
		if version.naturalcasecmp_to(best) > 0 and ResourceLoader.exists(mounts.path_join(version).path_join(ZEE_PROBE)):
			best = version
	return mounts.path_join(best) if best != "" else own
