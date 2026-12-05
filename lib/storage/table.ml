open Dovetail_core

type t = { kind : Relation.kind; rows : Engine.map }

(* The catalog: one sub-database mapping each table name to its
   [Marshal]-encoded kind. It is created lazily by the first [create], so every
   read below treats a missing catalog as an empty one.

   TODO(catalog-format): replace the Marshal round-trip with a hand-rolled
   encoding that does not depend on OCaml's runtime representation. *)
let catalog_map_name = "catalog"
let decode_kind bytes : Relation.kind = Marshal.from_string bytes 0
let encode_kind (kind : Relation.kind) = Marshal.to_string kind []

(* Apply [use_catalog] to the catalog, or give [if_missing] when no table
   has been created yet, so there is no catalog to open. *)
let with_catalog environment transaction ~if_missing use_catalog =
  match Engine.open_map environment transaction ~name:catalog_map_name with
  | None -> if_missing
  | Some catalog -> use_catalog catalog

let read_catalog_entry environment transaction ~table_name =
  with_catalog environment transaction ~if_missing:None (fun catalog ->
      Engine.get catalog transaction ~key:table_name |> Option.map decode_kind)

let write_catalog_entry environment transaction ~table_name kind =
  let catalog =
    Engine.create_map environment transaction ~name:catalog_map_name
  in
  Engine.put catalog transaction ~key:table_name ~value:(encode_kind kind)

let delete_catalog_entry environment transaction ~table_name =
  with_catalog environment transaction ~if_missing:() (fun catalog ->
      Engine.delete catalog transaction ~key:table_name)

(* Every catalog entry as [(table_name, encoded kind)], in byte-sorted name
   order. *)
let read_catalog_entries environment transaction =
  with_catalog environment transaction ~if_missing:[] (fun catalog ->
      Engine.with_iter_seq catalog transaction List.of_seq)

(* The name of the sub-database holding [table_name]'s rows. The [table:]
   prefix keeps row sub-databases apart from the catalog. *)
let rows_map_name table_name = "table:" ^ table_name

let find environment transaction ~table_name =
  match read_catalog_entry environment transaction ~table_name with
  | None -> None
  | Some kind -> (
      match
        Engine.open_map environment transaction ~name:(rows_map_name table_name)
      with
      | Some rows -> Some { kind; rows }
      | None ->
          failwith
            (Printf.sprintf
               "Storage.Table.find: catalog has %S but no rows sub-database"
               table_name))

let kind table = table.kind
let find_kind = read_catalog_entry

let list_names environment transaction =
  read_catalog_entries environment transaction |> List.map fst

let catalog_kind environment transaction : Catalog.kind =
  let relation_kinds =
    read_catalog_entries environment transaction
    |> List.map (fun (table_name, bytes) -> (table_name, decode_kind bytes))
  in
  { relation_kinds }

let with_rows table transaction continue =
  Engine.with_iter_seq table.rows transaction (fun pairs ->
      continue (Seq.map (Row_codec.decode_row table.kind) pairs))

let lookup table transaction key =
  let encoded_key = Row_codec.encode_key [ Scalar.Int64 key ] in
  Engine.get table.rows transaction ~key:encoded_key
  |> Option.map (fun value_bytes ->
      Row_codec.decode_row table.kind (encoded_key, value_bytes))

let create environment transaction ~table_name kind =
  Row_codec.check_key_shape kind;
  if Option.is_some (read_catalog_entry environment transaction ~table_name)
  then
    invalid_arg
      (Printf.sprintf "Storage.Table.create: %S already exists" table_name);
  let rows =
    Engine.create_map environment transaction ~name:(rows_map_name table_name)
  in
  write_catalog_entry environment transaction ~table_name kind;
  { kind; rows }

(* A row's key bytes are its primary key, so a stored value at those bytes
   means a row with the same primary key already exists. *)
let insert table transaction row =
  let key, value = Row_codec.encode_row table.kind row in
  match Engine.get table.rows transaction ~key with
  | Some _ -> Error `Duplicate_key
  | None ->
      Engine.put table.rows transaction ~key ~value;
      Ok ()

let drop environment transaction ~table_name =
  if Option.is_none (read_catalog_entry environment transaction ~table_name)
  then
    invalid_arg
      (Printf.sprintf "Storage.Table.drop: %S does not exist" table_name);
  Engine.drop_map environment transaction ~name:(rows_map_name table_name);
  delete_catalog_entry environment transaction ~table_name
