open Dovetail_core
module Storage = Dovetail_storage
module Plan = Dovetail_plan

(* What storage found for a table that's in the schema. Every such table is
   stored, so it's never [None]. *)
let expect_stored = function Some found -> found | None -> assert false

let find ~schema environment transaction table_name =
  Schema.find_declaration schema table_name
  |> Option.map (fun declaration : Plan.Table_summary.t ->
      {
        declaration;
        row_count =
          lazy
            (expect_stored
               (Storage.Table.find_row_count environment transaction ~table_name));
        find_index_with_fewest_reads =
          (fun ~limit candidates ->
            let table =
              expect_stored
                (Storage.Table.find environment transaction ~table_name)
            in
            Storage.Table.find_index_with_fewest_reads table transaction ~limit
              candidates);
      })
