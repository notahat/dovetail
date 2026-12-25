open Dovetail_core
module Storage = Dovetail_storage

let users_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "users" };
        { name = "name"; kind = String; qualifier = Some "users" };
        { name = "email"; kind = String; qualifier = Some "users" };
        { name = "active"; kind = Bool; qualifier = Some "users" };
      ];
    refinements = [ Key [ { qualifier = Some "users"; name = "id" } ] ];
  }

let users_rows : Row.value list =
  [
    [| Int64 1L; String "Alice"; String "alice@example.com"; Bool true |];
    [| Int64 2L; String "Bob"; String "bob@example.com"; Bool false |];
    [| Int64 3L; String "Carol"; String "carol@example.com"; Bool true |];
    [| Int64 4L; String "Dave"; String "dave@example.com"; Bool true |];
    [| Int64 5L; String "Eve"; String "eve@example.com"; Bool false |];
  ]

let orders_kind : Relation.kind =
  {
    row_kind =
      [
        { name = "id"; kind = Int64; qualifier = Some "orders" };
        { name = "user_id"; kind = Int64; qualifier = Some "orders" };
        { name = "description"; kind = String; qualifier = Some "orders" };
        { name = "amount"; kind = Int64; qualifier = Some "orders" };
      ];
    refinements = [ Key [ { qualifier = Some "orders"; name = "id" } ] ];
  }

let orders_rows : Row.value list =
  [
    [| Int64 1L; Int64 1L; String "Coffee"; Int64 5L |];
    [| Int64 2L; Int64 1L; String "Bagel"; Int64 4L |];
    [| Int64 3L; Int64 2L; String "Tea"; Int64 3L |];
    [| Int64 4L; Int64 3L; String "Sandwich"; Int64 8L |];
    [| Int64 5L; Int64 3L; String "Cake"; Int64 6L |];
    [| Int64 6L; Int64 5L; String "Cookie"; Int64 2L |];
  ]

(* Store a table named [table_name] holding [rows], if the catalog doesn't
   already have one. The fixture rows have distinct keys, so a
   duplicate means the fixture itself is broken. *)
let populate_table environment transaction ~table_name ~kind ~rows =
  match Storage.Table.find environment transaction ~table_name with
  | Some _ -> ()
  | None ->
      let table =
        Storage.Table.create environment transaction ~table_name
          { kind; generated_attribute = None; indexed_attributes = [] }
      in
      List.iter
        (fun row ->
          match Storage.Table.insert table transaction row with
          | Ok () -> ()
          | Error `Duplicate_key ->
              failwith
                (Printf.sprintf "Fixture: %S has a duplicate key" table_name)
          | Error `Key_too_long ->
              failwith
                (Printf.sprintf "Fixture: %S has a key that's too long"
                   table_name))
        rows

let populate_if_empty environment =
  Storage.Engine.with_write_transaction environment (fun transaction ->
      populate_table environment transaction ~table_name:"users"
        ~kind:users_kind ~rows:users_rows;
      populate_table environment transaction ~table_name:"orders"
        ~kind:orders_kind ~rows:orders_rows)
