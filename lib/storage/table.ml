(* Core is qualified rather than opened here: opening it would make the bare
   name [Catalog] refer to [Dovetail_core.Catalog] instead of this library's
   own [Catalog]. *)
type t = { kind : Dovetail_core.Relation.kind; rows : Engine.map }

(* The name of the sub-database holding [table_name]'s rows. The [table:]
   prefix keeps row sub-databases apart from the catalog's own. *)
let rows_map_name table_name = "table:" ^ table_name

let find environment transaction ~table_name =
  match Catalog.get environment transaction ~table_name with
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

let with_rows table transaction continue =
  Engine.with_iter_seq table.rows transaction (fun pairs ->
      continue (Seq.map (Row_codec.decode_row table.kind) pairs))

let lookup table transaction key =
  let encoded_key = Encoding.encode_int64_key key in
  Engine.get table.rows transaction ~key:encoded_key
  |> Option.map (fun value_bytes ->
      Row_codec.decode_row table.kind (encoded_key, value_bytes))

let create environment transaction ~table_name kind =
  if Option.is_some (Catalog.get environment transaction ~table_name) then
    invalid_arg
      (Printf.sprintf "Storage.Table.create: %S already exists" table_name);
  let rows =
    Engine.create_map environment transaction ~name:(rows_map_name table_name)
  in
  Catalog.put environment transaction ~table_name kind;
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
  if Option.is_none (Catalog.get environment transaction ~table_name) then
    invalid_arg
      (Printf.sprintf "Storage.Table.drop: %S does not exist" table_name);
  Engine.drop_map environment transaction ~name:(rows_map_name table_name);
  Catalog.delete environment transaction ~table_name
