(** The checks {!Typecheck} makes on an [Insert] node itself.

    An insert writes its source's rows into a stored table, matching attributes
    by bare name, qualifiers ignored. These checks find the target table in the
    schema and compare the source's attributes against it. The source may leave
    out the attribute the table generates, if any. Giving [none] for that
    attribute is an error, not another way to ask for a value: a [Uuid]
    attribute never holds [none], generated or not. Checking the source sub-plan
    for errors of its own, and that it yields a relation or a row at all, is the
    walker's job in {!Typecheck}. *)

open Dovetail_core

val check :
  schema:Schema.t ->
  table_name:string ->
  source:Logical.t ->
  is_source_clean:bool ->
  Typecheck_error.t list
(** [check ~schema ~table_name ~source ~is_source_clean] reports an unknown
    target [table_name] or, when the target exists, the source's attribute
    mismatches: repeated bare names first, then a differing attribute set, then
    per-attribute kind mismatches, each check running only when the one before
    it found nothing. The attribute checks are skipped unless [is_source_clean],
    since a source with errors of its own has a degraded kind that would produce
    false mismatches, and for a source that is neither a relation nor a row,
    whose rung error the walker reports. *)
