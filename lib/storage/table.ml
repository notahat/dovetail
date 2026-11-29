(* Core is qualified rather than opened here: opening it would make the bare
   name [Catalog] refer to [Dovetail_core.Catalog] instead of this library's
   own [Catalog]. *)
type t = { kind : Dovetail_core.Relation.kind; rows : Engine.map }

let find environment transaction ~table_name =
  match Catalog.get environment transaction ~table_name with
  | None -> None
  | Some kind -> (
      match
        Engine.open_map environment transaction
          ~name:(Catalog.table_subdb_name table_name)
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
