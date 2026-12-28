import Lean

/-!
# Axiom check

Fails if any declaration in the given libraries depends on an axiom other than
Lean's three standard ones. It follows the compiled declarations the way
`#print axioms` does, but with its own code, because Lean's changes between
versions. It finds `sorry`, `native_decide` and custom axioms
however they were written or wherever they were imported from.

Run through `check_axioms.sh`, which supplies the library names.
-/

open Lean

/-- The axioms that ordinary classical Lean proofs rest on. -/
def standardAxioms : List Name := [``propext, ``Classical.choice, ``Quot.sound]

/-- The constants a declaration refers to, which are what `#print axioms`
follows. -/
def directDeps : ConstantInfo → Array Name
  | .inductInfo v => v.type.getUsedConstants ++ v.ctors.toArray
  | .defnInfo v => v.type.getUsedConstants ++ v.value.getUsedConstants
  | .thmInfo v => v.type.getUsedConstants ++ v.value.getUsedConstants
  | .opaqueInfo v => v.type.getUsedConstants ++ v.value.getUsedConstants
  | .quotInfo _ => #[]
  | info => info.type.getUsedConstants

/-- Every constant that `todo` depends on, including `todo` itself. -/
partial def dependencies (env : Environment) : List Name → NameSet → NameSet
  | [], seen => seen
  | c :: rest, seen =>
    if seen.contains c then dependencies env rest seen
    else
      let deps := (env.find? c).elim #[] directDeps
      dependencies env (deps.foldl (fun todo dep => dep :: todo) rest) (seen.insert c)

/-- Every constant that reaches `target`, given the reversed dependencies. -/
partial def dependents (users : Std.HashMap Name (Array Name)) (target : Name) : NameSet :=
  go [target] {}
where
  go : List Name → NameSet → NameSet
    | [], seen => seen
    | c :: rest, seen =>
      if seen.contains c then go rest seen
      else go ((users.getD c #[]).toList ++ rest) (seen.insert c)

def main (args : List String) : IO UInt32 := do
  let roots := args.map String.toName
  if roots.isEmpty then
    IO.println "ERROR: No libraries given to the axiom check."
    return 1
  initSearchPath (← findSysroot)
  let env ← importModules (roots.toArray.map fun root => { module := root }) {}

  -- The project's own declarations. Unsafe and partial ones cannot be used in
  -- a proof, and Lean generates some itself.
  let mut own : Array (Name × Name) := #[]
  for module in env.header.moduleNames, data in env.header.moduleData do
    unless roots.any (·.isPrefixOf module) do continue
    for name in data.constNames, info in data.constants do
      unless info.isUnsafe || info.isPartial do
        own := own.push (module, name)

  -- A library with no declarations would pass without anything having been
  -- checked. One such library is fine: `example`s leave no declaration behind.
  if own.isEmpty then
    IO.println s!"ERROR: No declarations found in {roots}, so there is nothing to check."
    return 1
  for root in roots do
    unless own.any fun (module, _) => root.isPrefixOf module do
      IO.println s!"NOTE: {root} has no named declarations; `example`s are not checked."

  let visited := (dependencies env (own.toList.map (·.2)) {}).toList
  let extra := visited.toArray.filter fun name =>
    (env.find? name matches some (.axiomInfo _)) && !standardAxioms.contains name
  if extra.isEmpty then
    IO.println s!"✓ All {own.size} declarations rest on Lean's standard axioms only."
    return 0

  -- Something is wrong, so work out which declarations are affected.
  let mut users : Std.HashMap Name (Array Name) := {}
  for name in visited do
    if let some info := env.find? name then
      for dep in directDeps info do
        users := users.insert dep ((users.getD dep #[]).push name)

  IO.println "ERROR: Found declarations that depend on non-standard axioms."
  IO.println "'sorryAx' means an unfinished proof; 'ofReduceBool' or a 'native' name means native_decide."
  for ax in extra.qsort Name.lt do
    let reached := dependents users ax
    let affected := own.filter fun (_, name) => reached.contains name
    -- Generated helpers only add noise beside the declaration they belong to.
    let named := affected.filter fun (_, name) => !name.isInternalDetail
    let shown := if named.isEmpty then affected else named
    IO.println s!"{ax}: {shown.size} declaration(s)"
    for (module, name) in shown.qsort fun a b => a.2.lt b.2 do
      IO.println s!"  {module}: {name}"
  return 1
