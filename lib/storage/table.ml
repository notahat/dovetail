open Dovetail_core

(* An index on one of a table's attributes, made by [create_index]. The key's
   index isn't one of these: it's the table's [rows]. *)
type index = {
  attribute : Row.attribute;
      (* The indexed attribute. Its name says which index this is, and its kind
         says how to encode its values. *)
  position : int;
      (* Where the attribute's value is in each of the table's rows. A row is an
         array of values without their names. *)
  entries : Engine.map; (* The subDB that holds the index's entries. *)
}

type t = {
  declaration : Table_declaration.t;
  rows : Engine.map;
  indexes : index list;
}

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

(* The name of the subDB holding [table_name]'s index on [attribute_name]. No
   two indexes share one, since a name can't have a colon in it. *)
let index_map_name ~table_name ~attribute_name =
  Printf.sprintf "index:%s:%s" table_name attribute_name

(* The position and declaration of [kind]'s attribute called [attribute_name].
   Raises [Invalid_argument] if there isn't one, which only happens when
   [create_index] is asked for it: a declaration never lists an index on an
   attribute that isn't there. *)
let find_attribute (kind : Relation.kind) attribute_name =
  match
    Row.find_attribute kind.row_kind { qualifier = None; name = attribute_name }
  with
  | Ok found -> found
  | Error message -> invalid_arg ("Table.create_index: " ^ message)

let find environment transaction ~table_name =
  let open_map ~holding name =
    match Engine.open_map environment transaction ~name with
    | Some map -> map
    | None ->
        failwith
          (Printf.sprintf "Table.find: catalog has %S but no %s subDB"
             table_name holding)
  in
  let open_index kind attribute_name =
    let position, attribute = find_attribute kind attribute_name in
    let entries =
      open_map ~holding:"index" (index_map_name ~table_name ~attribute_name)
    in
    { position; attribute; entries }
  in
  read_catalog_entry environment transaction ~table_name
  |> Option.map (fun (declaration : Table_declaration.t) ->
      {
        declaration;
        rows = open_map ~holding:"rows" (rows_map_name table_name);
        indexes =
          List.map (open_index declaration.kind) declaration.indexed_attributes;
      })

let declaration table = table.declaration
let kind table = table.declaration.kind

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

let rec is_prefix names all_names =
  match (names, all_names) with
  | [], _ -> true
  | name :: names, first_name :: other_names ->
      name = first_name && is_prefix names other_names
  | _ :: _, [] -> false

let decode_row table = Row_codec.decode_row (kind table)

(* The rows in [range] of the table's key. *)
let with_rows_in_key_range table transaction range continue =
  match Row_codec.encode_range range with
  | None -> continue Seq.empty
  | Some { start; stop } ->
      Engine.with_iter_seq ~start ?stop table.rows transaction (fun pairs ->
          continue (Seq.map (decode_row table) pairs))

(* The rows with [value] for the attribute of [index]. *)
let with_rows_with_value table transaction { position; attribute; entries }
    value continue =
  let { start; stop } : Row_codec.byte_range =
    Index_codec.encode_range attribute.kind value
  in
  let read_row (_entry_bytes, key_bytes) =
    match Engine.get table.rows transaction ~key:key_bytes with
    | Some value_bytes -> decode_row table (key_bytes, value_bytes)
    (* Every index entry is for a stored row. *)
    | None -> assert false
  in
  (* An entry holds only the start of a long value, so the row's own value has to
     be checked. *)
  let has_value (row : Row.value) = row.(position) = value in
  Engine.with_iter_seq ~start ?stop entries transaction (fun pairs ->
      continue (Seq.filter has_value (Seq.map read_row pairs)))

let with_rows_in_range table transaction (index : Index.t)
    (range : Attribute_range.t) continue =
  let reject message =
    invalid_arg
      (Printf.sprintf "Table.with_rows_in_range: the index on %s %s"
         (String.concat ", " index.attribute_names)
         message)
  in
  if not (List.mem index (Table_declaration.indexes table.declaration)) then
    reject "doesn't exist";
  let range_names = Attribute_range.attribute_names range in
  (* A range on other attributes would give the wrong rows, rather than fail. *)
  if not (is_prefix range_names index.attribute_names) then
    reject ("doesn't start with " ^ String.concat ", " range_names);
  if Index.holds_rows index then
    with_rows_in_key_range table transaction range continue
  else
    match range with
    | { equalities = [ (attribute_name, value) ]; limits = None } ->
        let index =
          List.find
            (fun index -> index.attribute.name = attribute_name)
            table.indexes
        in
        with_rows_with_value table transaction index value continue
    | _ -> reject "can only find one value"

let lookup table transaction key_values =
  let value_count = List.length key_values in
  let attribute_count = List.length (Relation.key_names (kind table)) in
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
  { declaration; rows; indexes = [] }

(* Add the entry for [row], whose key is [key_bytes], to an index. *)
let put_index_entry transaction { position; attribute; entries } ~key_bytes
    (row : Row.value) =
  let key, value =
    Index_codec.encode_entry attribute.kind row.(position) ~key_bytes
  in
  Engine.put entries transaction ~key ~value

let create_index environment transaction ~table_name ~attribute_name =
  match find environment transaction ~table_name with
  | None ->
      invalid_arg
        (Printf.sprintf "Table.create_index: unknown table %S" table_name)
  | Some { declaration; rows; _ } ->
      let position, attribute =
        find_attribute declaration.kind attribute_name
      in
      if List.mem attribute_name declaration.indexed_attributes then
        invalid_arg
          (Printf.sprintf "Table.create_index: %S already has an index"
             attribute_name);
      let entries =
        Engine.create_map environment transaction
          ~name:(index_map_name ~table_name ~attribute_name)
      in
      let index = { position; attribute; entries } in
      Engine.with_iter_seq rows transaction
        (Seq.iter (fun (key_bytes, value_bytes) ->
             Row_codec.decode_row declaration.kind (key_bytes, value_bytes)
             |> put_index_entry transaction index ~key_bytes));
      write_catalog_entry environment transaction ~table_name
        {
          declaration with
          indexed_attributes =
            declaration.indexed_attributes @ [ attribute_name ];
        }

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
        List.iter
          (fun index -> put_index_entry transaction index ~key_bytes:key row)
          table.indexes;
        Ok ()

let drop environment transaction ~table_name =
  let drop_index attribute_name =
    Engine.drop_map environment transaction
      ~name:(index_map_name ~table_name ~attribute_name)
  in
  match read_catalog_entry environment transaction ~table_name with
  | Some declaration ->
      List.iter drop_index declaration.indexed_attributes;
      Engine.drop_map environment transaction ~name:(rows_map_name table_name);
      with_catalog environment transaction ~if_missing:() (fun catalog ->
          Engine.delete catalog transaction ~key:table_name)
  | None ->
      invalid_arg (Printf.sprintf "Table.drop: unknown table %S" table_name)
