(** The version of the format that an environment's data is stored in.

    Table declarations and row values are stored with [Marshal], which doesn't
    check that the bytes it reads match the type it's reading them as. Reading
    data stored in another format can crash, or give wrong results. So each
    environment records the version of the format it was created with, as plain
    text that is safe to read whatever the format.

    Call {!check_or_record} straight after opening an environment, before
    reading or creating any tables. {!Engine.open_environment} doesn't call it.

    The version must change whenever data already stored would be misread: when
    the encoding of a key, row or index entry changes, or when the definition of
    {!Table_declaration.t}, {!Scalar.value} or any type they contain changes.
    Nothing detects a change that was made without a new version.

    Storing something new, such as another type of key, doesn't need a new
    version if the data already stored reads as before. An older Dovetail can't
    read a table that uses the addition, though, and fails when it tries.

    Out of scope: converting data between versions, and detecting data written
    by another version of OCaml, which [Marshal] may not be able to read. *)

val check_or_record : Engine.environment -> (unit, [ `Incompatible ]) result
(** [check_or_record environment] checks that [environment] uses the current
    format. If it has no version and no tables, as when it's new, this records
    the current version in it. It runs in a write transaction of its own, so
    call it outside any other.

    The version is stored as plain text under the key [version] in the subDB
    [format]. Every version of Dovetail must be able to find it there, so those
    names and that encoding can't change.

    Returns [Error `Incompatible], and leaves [environment] unchanged, if it has
    a different version, or has tables but no version, as it would if it was
    created before versions were recorded. *)
