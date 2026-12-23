open Dovetail_core

type t = { declaration : Table_declaration.t; rows : Engine.map }

(* The catalog: one subDB mapping each table name to its
   [Marshal]-encoded declaration. It is created lazily by the first
   [create], so every read below treats a missing catalog as an empty one.

   TODO(marshal-format): replace the Marshal round-trip with a hand-rolled
   encoding that does not depend on OCaml's runtime representation. *)
let catalog_map_name = "catalog"
let decode_declaration bytes : Table_declaration.t = Marshal.from_string bytes 0

let encode_declaration (declaration : Table_declaration.t) =
  Marshal.to_string declaration []

(* Apply [use_catalog] to the catalog, or give [if_missing] when no table
   has been created yet, so there is no catalog to open. *)
let with_catalog environment transaction ~if_missing use_catalog =
  match Engine.open_map environment transaction ~name:catalog_map_name with
  | None -> if_missing
  | Some catalog -> use_catalog catalog

let read_catalog_entry environment transaction ~table_name =
  with_catalog environment transaction ~if_missing:None (fun catalog ->
      Engine.get catalog transaction ~key:table_name
      |> Option.map decode_declaration)

let write_catalog_entry environment transaction ~table_name declaration =
  let catalog =
    Engine.create_map environment transaction ~name:catalog_map_name
  in
  Engine.put catalog transaction ~key:table_name
    ~value:(encode_declaration declaration)

(* Every catalog entry as [(table_name, encoded declaration)], in byte-sorted
   name order. *)
let read_catalog_entries environment transaction =
  with_catalog environment transaction ~if_missing:[] (fun catalog ->
      Engine.with_iter_seq catalog transaction List.of_seq)

(* The name of the subDB holding [table_name]'s rows. The [table:]
   prefix keeps row subDBs apart from the catalog. *)
let rows_map_name table_name = "table:" ^ table_name

let find environment transaction ~table_name =
  match read_catalog_entry environment transaction ~table_name with
  | None -> None
  | Some declaration -> (
      match
        Engine.open_map environment transaction ~name:(rows_map_name table_name)
      with
      | Some rows -> Some { declaration; rows }
      | None ->
          failwith
            (Printf.sprintf "Table.find: catalog has %S but no rows subDB"
               table_name))

let declaration table = table.declaration
let kind table = table.declaration.kind

let find_kind environment transaction ~table_name =
  read_catalog_entry environment transaction ~table_name
  |> Option.map (fun (declaration : Table_declaration.t) -> declaration.kind)

let find_row_count environment transaction ~table_name =
  find environment transaction ~table_name
  |> Option.map (fun table -> Engine.count_keys table.rows transaction)

let list_names environment transaction =
  read_catalog_entries environment transaction |> List.map fst

let catalog_schema environment transaction : Schema.t =
  let tables =
    read_catalog_entries environment transaction
    |> List.map (fun (table_name, bytes) ->
        (table_name, decode_declaration bytes))
  in
  { tables }

let with_rows table transaction continue =
  Engine.with_iter_seq table.rows transaction (fun pairs ->
      continue (Seq.map (Row_codec.decode_row (kind table)) pairs))

(* The bare names of [table]'s key, in declared order. *)
let key_names table =
  List.map
    (fun (reference : Row.attribute_reference) -> reference.name)
    (Relation.key_references (kind table))

let rec is_prefix names all_names =
  match (names, all_names) with
  | [], _ -> true
  | name :: names, first_name :: other_names ->
      name = first_name && is_prefix names other_names
  | _ :: _, [] -> false

let with_rows_in_range table transaction range continue =
  let range_names = Attribute_range.attribute_names range in
  (* A range on other attributes would give the wrong rows, rather than fail. *)
  if not (is_prefix range_names (key_names table)) then
    invalid_arg
      (Printf.sprintf "Table.with_rows_in_range: the key doesn't start with %s"
         (String.concat ", " range_names));
  match Row_codec.encode_range range with
  | None -> continue Seq.empty
  | Some { start; stop } ->
      Engine.with_iter_seq ~start ?stop table.rows transaction (fun pairs ->
          continue (Seq.map (Row_codec.decode_row (kind table)) pairs))

let lookup table transaction key_values =
  let value_count = List.length key_values in
  let attribute_count = List.length (Relation.key_references (kind table)) in
  (* A key with too few values would match no row, so the mistake would
     otherwise look like a missing row. *)
  if value_count <> attribute_count then
    invalid_arg
      (Printf.sprintf
         "Table.lookup: got %d value(s) for a key of %d attribute(s)"
         value_count attribute_count);
  let encoded_key = Row_codec.encode_key key_values in
  Engine.get table.rows transaction ~key:encoded_key
  |> Option.map (fun value_bytes ->
      Row_codec.decode_row (kind table) (encoded_key, value_bytes))

let create environment transaction ~table_name
    (declaration : Table_declaration.t) =
  Row_codec.check_key_shape declaration.kind;
  if Option.is_some (read_catalog_entry environment transaction ~table_name)
  then invalid_arg (Printf.sprintf "Table.create: %S already exists" table_name);
  let rows =
    Engine.create_map environment transaction ~name:(rows_map_name table_name)
  in
  write_catalog_entry environment transaction ~table_name declaration;
  { declaration; rows }

(* A row's key bytes are its key, so a stored value at those bytes
   means a row with the same key already exists. *)
let insert table transaction row =
  let key, value = Row_codec.encode_row (kind table) row in
  if String.length key > Engine.max_key_length then Error `Key_too_long
  else
    match Engine.get table.rows transaction ~key with
    | Some _ -> Error `Duplicate_key
    | None ->
        Engine.put table.rows transaction ~key ~value;
        Ok ()

let drop environment transaction ~table_name =
  match Engine.open_map environment transaction ~name:catalog_map_name with
  | Some catalog when Engine.get catalog transaction ~key:table_name <> None ->
      Engine.drop_map environment transaction ~name:(rows_map_name table_name);
      Engine.delete catalog transaction ~key:table_name
  | Some _ | None ->
      invalid_arg (Printf.sprintf "Table.drop: unknown table %S" table_name)
