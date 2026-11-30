let current_version = "1"

(* The sub-database holding the version, and the version's key in it. Every
   version of Dovetail must be able to find the version, so these names and
   its plain text encoding can't change. *)
let map_name = "format"
let version_key = "version"

let read_version environment transaction =
  Option.bind (Engine.open_map environment transaction ~name:map_name)
    (fun map -> Engine.get map transaction ~key:version_key)

let record_current_version environment transaction =
  let map = Engine.create_map environment transaction ~name:map_name in
  Engine.put map transaction ~key:version_key ~value:current_version

(* Listing the tables is safe whatever the format, since it reads their names
   without decoding their kinds. *)
let has_tables environment transaction =
  Table.list_names environment transaction <> []

let check_or_record environment =
  Engine.with_write_transaction environment (fun transaction ->
      match read_version environment transaction with
      | Some version when String.equal version current_version -> Ok ()
      | Some _ -> Error `Incompatible
      | None when has_tables environment transaction -> Error `Incompatible
      | None ->
          record_current_version environment transaction;
          Ok ())
