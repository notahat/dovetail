(** The example tables that the [--demo-data] flag and the documentation
    doctests use: [users] (id, name, email, an optional phone, active) and
    [orders] (id, user_id, description, amount), with a few rows each.

    They are made by running a script of RA statements through {!Repl.run}, so
    seeding goes through the same path a user's [create] and [insert] do. *)

module Storage := Dovetail_storage

val run : Storage.Engine.environment -> unit
(** [run environment] seeds the example tables into [environment] by feeding the
    script through {!Repl.run}, capturing its output. Idempotent at the table
    level: if every table the script creates is already in the catalog, [run]
    returns without writes. Otherwise it runs the whole script and raises
    [Failure "Demo_data.run: <line>"], with the first error line, if the
    captured output has one, so a script bug surfaces loudly instead of being
    absorbed by the REPL's per-line error guard. *)
