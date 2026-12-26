(** Compares two versions of Dovetail on random joins and restricts, and on a
    few queries that a change has made much slower, or could.

    Run it after changing how queries run, to find queries that now give
    different rows or do much more work. Work is the rows scanned, keys looked
    up and row pairs considered, as [--show-physical] reports, added up. Work is
    the same on every run, where a time isn't, so any difference comes from the
    change. It doesn't say how long a query takes.

    This isn't one of the tests, because it needs a binary of an earlier
    version, built in a worktree of its own:

    {v
    git worktree add /tmp/before <commit>
    (cd /tmp/before && dune build)
    _build/default/test/compare_work/compare_work.exe \
      /tmp/before/_build/default/bin/main.exe _build/default/bin/main.exe
    git worktree remove /tmp/before
    v}

    It fails if any query gives different rows. Queries that do more work are
    only listed, since a change can be worth making even if a few queries lose
    by it. *)

let random_join_count = 1000
let random_restrict_count = 500

(* A query is listed if its work grew at least this many times. *)
let much_more_work = 1.5
let listed_query_count = 10

(* {1 Making queries} *)

(* An attribute is a name, with how many different values it has. *)
type table = {
  table_name : string;
  row_count : int;
  key : string;
  attributes : (string * int) list;
  indexed_attributes : string list;
}

(* The sizes differ, so that it matters how a join is run. *)
let tables =
  [
    {
      table_name = "orders";
      row_count = 400;
      key = "id";
      attributes = [ ("id", 400); ("customer_id", 100); ("country", 5) ];
      indexed_attributes = [ "customer_id"; "country" ];
    };
    {
      table_name = "customers";
      row_count = 100;
      key = "id";
      attributes = [ ("id", 100); ("country", 5); ("referrer", 30) ];
      indexed_attributes = [ "referrer" ];
    };
    {
      table_name = "items";
      row_count = 600;
      key = "order_id, line";
      attributes = [ ("order_id", 120); ("line", 5); ("product_id", 30) ];
      indexed_attributes = [ "product_id" ];
    };
    {
      table_name = "products";
      row_count = 30;
      key = "id";
      attributes = [ ("id", 30); ("category", 7); ("supplier", 2) ];
      indexed_attributes = [ "supplier" ];
    };
    (* A lookup by the start of this key finds a fifth of the table. *)
    {
      table_name = "deliveries";
      row_count = 500;
      key = "country, number";
      attributes = [ ("country", 5); ("number", 500); ("customer_id", 100) ];
      indexed_attributes = [ "customer_id" ];
    };
    (* An index on [recent] or [late] finds most of the table for one value, and
       few rows for the other. *)
    {
      table_name = "visits";
      row_count = 2000;
      key = "id";
      attributes =
        [ ("id", 2000); ("customer_id", 100); ("recent", 2); ("late", 2) ];
      indexed_attributes = [ "customer_id"; "recent"; "late" ];
    };
  ]

(* The equalities to join on, each between attributes of two tables. Some are on
   keys, and some are on attributes with few values. *)
let equalities =
  [
    (("orders", "customer_id"), ("customers", "id"));
    (("orders", "id"), ("customers", "id"));
    (("orders", "country"), ("customers", "country"));
    (("items", "order_id"), ("orders", "id"));
    (("items", "line"), ("orders", "country"));
    (("items", "product_id"), ("products", "id"));
    (("items", "product_id"), ("customers", "referrer"));
    (("customers", "referrer"), ("products", "id"));
    (("customers", "country"), ("products", "category"));
    (("deliveries", "country"), ("customers", "country"));
    (("deliveries", "country"), ("orders", "country"));
    (("deliveries", "customer_id"), ("customers", "id"));
    (("deliveries", "number"), ("orders", "id"));
    (("deliveries", "country"), ("products", "id"));
    (("visits", "customer_id"), ("customers", "id"));
    (("visits", "customer_id"), ("orders", "customer_id"));
    (("visits", "id"), ("orders", "id"));
  ]

(* A query that creates [table] and fills it with rows. The values are spread evenly, with these exceptions:

   - One customer has half of the deliveries. A join chosen by how many rows a
     customer has on average can be a bad one for that customer.
   - Nine in ten visits are recent.
   - The last six in ten visits are late, so reading visits in key order takes a
     while to reach one. *)
let make_create_query table =
  let make_value position (attribute_name, value_count) =
    match (table.table_name, attribute_name) with
    (* An order's items are next to each other, and differ by line. *)
    | "items", "order_id" -> position / 5
    | "deliveries", "customer_id" when position mod 2 = 0 -> 0
    | "visits", "recent" -> if position mod 10 = 0 then 0 else 1
    | "visits", "late" -> if position < table.row_count * 4 / 10 then 0 else 1
    | _ -> position mod value_count
  in
  let make_row position =
    table.attributes
    |> List.map (fun attribute -> string_of_int (make_value position attribute))
    |> String.concat ", " |> Printf.sprintf "(%s)"
  in
  Printf.sprintf "{%s}[%s] key {%s} | create %s"
    (String.concat ", " (List.map fst table.attributes))
    (String.concat ", " (List.init table.row_count make_row))
    table.key table.table_name

(* The queries that make [table]'s indexes. *)
let make_index_queries table =
  List.map
    (Printf.sprintf "index %s, on: %s" table.table_name)
    table.indexed_attributes

let pick choices = List.nth choices (Random.int (List.length choices))

let shuffle items =
  items
  |> List.map (fun item -> (Random.bits (), item))
  |> List.sort (fun (first, _) (second, _) -> Int.compare first second)
  |> List.map snd

(* A random attribute of [table], qualified by the table's name, with how many
   different values it has. *)
let pick_attribute table =
  let attribute_name, value_count = pick table.attributes in
  (table.table_name ^ "." ^ attribute_name, value_count)

(* A random comparison of one of [table]'s attributes with a value. *)
let make_condition table =
  let reference, value_count = pick_attribute table in
  Printf.sprintf "%s %s %d" reference
    (pick [ "="; "<"; ">=" ])
    (Random.int value_count)

(* The equalities between [left] and [right], as conditions, each written a
   random way round. *)
let make_equalities left right =
  let is_between ((first_table, _), (second_table, _)) =
    (first_table, second_table) = (left.table_name, right.table_name)
    || (first_table, second_table) = (right.table_name, left.table_name)
  in
  let make_equality ((first_table, first_name), (second_table, second_name)) =
    [ first_table ^ "." ^ first_name; second_table ^ "." ^ second_name ]
    |> shuffle |> String.concat " = "
  in
  equalities |> List.filter is_between |> List.map make_equality

(* A random join of [left] and [right] on some of [equalities], perhaps with
   other conditions. *)
let make_join left right equalities =
  let equality_count = 1 + Random.int (List.length equalities) in
  let conditions =
    List.take equality_count (shuffle equalities)
    @ List.init
        (pick [ 0; 0; 1; 2 ])
        (fun _ -> make_condition (pick [ left; right ]))
  in
  Printf.sprintf "%s | join %s, on: %s" left.table_name right.table_name
    (String.concat " and " (shuffle conditions))

(* A random join, sometimes in an [exists] that runs once per row. *)
let rec make_join_query () =
  match shuffle tables with
  | left :: right :: enclosing :: _ -> (
      match make_equalities left right with
      | [] -> make_join_query ()
      | equalities ->
          let join = make_join left right equalities in
          if Random.int 4 > 0 then join
          else
            Printf.sprintf "%s | restrict %s and exists(%s | restrict %s = %s)"
              enclosing.table_name (make_condition enclosing) join
              (fst (pick_attribute left))
              (fst (pick_attribute enclosing)))
  (* There are more than three tables. *)
  | _ -> assert false

(* A random restrict of one table, sometimes in an [exists]. *)
let make_restrict_query () =
  match shuffle tables with
  | table :: enclosing :: _ ->
      let conditions =
        List.init (1 + Random.int 3) (fun _ -> make_condition table)
      in
      let restrict =
        Printf.sprintf "%s | restrict %s" table.table_name
          (String.concat " and " conditions)
      in
      if Random.int 4 > 0 then restrict
      else
        Printf.sprintf "%s | restrict %s and exists(%s)" enclosing.table_name
          (make_condition enclosing) restrict
  (* There are more than two tables. *)
  | _ -> assert false

(* A query for each way that choosing to use an index has gone badly wrong, or
   would with a rule missing, which random queries may not show. *)
let known_risks =
  [
    (* Another condition finds a few rows of the table with the index. *)
    "products | join items, on: items.product_id = products.id and \
     items.order_id = 21 and products.category = 3";
    (* The start of the key finds fewer rows than the index, because this
       customer has far more deliveries than most. *)
    "customers | restrict customers.id = 0 | join products, on: \
     customers.referrer = products.id | join deliveries, on: products.id = \
     deliveries.country and customers.id = deliveries.customer_id";
    (* Each customer is there once for every order. *)
    "products | restrict products.id = 1 and exists(orders | join customers, \
     on: orders.customer_id = customers.id | join deliveries, on: customers.id \
     = deliveries.customer_id and deliveries.number < 0)";
    (* An index that finds most visits stops the join from looking them up by
       customer. *)
    "customers | restrict customers.id = 7 | join visits, on: customers.id = \
     visits.customer_id and visits.recent = 1";
    (* The same join in a subquery, for a customer with no visits. *)
    "customers | restrict customers.id = 1 and exists((customers as c) | \
     restrict c.id = 100000 | join visits, on: c.id = visits.customer_id and \
     visits.recent = 1)";
    (* There are more customers than guessed, and few of the visits are read. *)
    "customers | restrict customers.country = 3 | join visits, on: \
     customers.id = visits.customer_id and visits.id < 100";
    (* One late visit is enough, and an index finds it at once. *)
    "customers | restrict customers.id = 1 and exists(visits | restrict \
     visits.late = 1)";
  ]

(* {1 Running queries} *)

type outcome = {
  rows : string list;  (** As printed, and sorted, since rows have no order. *)
  work : int;
}

(* The outcomes in [lines], what a binary prints for a list of queries. *)
let rec read_outcomes lines =
  let is_not heading line = line <> heading in
  match List.drop_while (is_not "== Result ==") lines with
  | [] -> []
  | _heading :: lines -> (
      let result = List.take_while (is_not "== Work counts ==") lines in
      match List.drop_while (is_not "== Work counts ==") lines with
      | _heading :: counts :: lines ->
          let remove_comma line =
            if String.ends_with ~suffix:"," line then
              String.sub line 0 (String.length line - 1)
            else line
          in
          let work =
            Scanf.sscanf counts
              "rows scanned: %d, key lookups: %d, row pairs: %d"
              (fun rows_scanned key_lookups row_pairs ->
                rows_scanned + key_lookups + row_pairs)
          in
          let rows = List.sort String.compare (List.map remove_comma result) in
          { rows; work } :: read_outcomes lines
      | _ -> failwith "a result has no work counts")

(* Runs [queries] with [binary] on the database in [directory], and returns their
   outcomes. Fails if any query does. The queries and the output go through files
   in [directory], because a pipe could fill up and block the binary. *)
let run_queries ~binary ~directory queries =
  let input_path = Filename.concat directory "input" in
  let output_path = Filename.concat directory "output" in
  Out_channel.with_open_text input_path (fun input ->
      List.iter (fun query -> Printf.fprintf input "%s\n" query) queries);
  let command =
    Filename.quote_command binary ~stdin:input_path ~stdout:output_path
      [ "--show-physical"; directory ]
  in
  if Sys.command command <> 0 then failwith (binary ^ " failed");
  let outcomes =
    read_outcomes (In_channel.with_open_text output_path In_channel.input_lines)
  in
  if List.length outcomes <> List.length queries then
    failwith (binary ^ " gave an error for some queries");
  outcomes

(* {1 Comparing} *)

type comparison = { query : string; before : outcome; after : outcome }

(* How many times as much work the query does now. No work counts as a little, so
   that a query that never did any has a ratio of 1. *)
let work_ratio { before; after; _ } =
  float_of_int (max 1 after.work) /. float_of_int (max 1 before.work)

(* Runs the same random queries with both binaries, on the same tables. *)
let compare_versions ~before_binary ~after_binary =
  Test_helpers.with_temp_directory @@ fun directory ->
  let queries =
    known_risks
    @ List.init random_join_count (fun _ -> make_join_query ())
    @ List.init random_restrict_count (fun _ -> make_restrict_query ())
  in
  let create_queries =
    List.map make_create_query tables
    @ List.concat_map make_index_queries tables
  in
  ignore (run_queries ~binary:before_binary ~directory create_queries);
  let before = run_queries ~binary:before_binary ~directory queries in
  let after = run_queries ~binary:after_binary ~directory queries in
  List.map2
    (fun query (before, after) -> { query; before; after })
    queries
    (List.combine before after)

let has_different_rows { before; after; _ } = before.rows <> after.rows

let print_report comparisons =
  let with_different_rows = List.filter has_different_rows comparisons in
  let with_more_work =
    comparisons
    |> List.filter (fun comparison -> work_ratio comparison >= much_more_work)
    |> List.sort (fun first second ->
        Float.compare (work_ratio second) (work_ratio first))
  in
  let with_less_work =
    List.filter
      (fun comparison -> work_ratio comparison <= 1. /. much_more_work)
      comparisons
  in
  Printf.printf "%d queries: %d give different rows\n" (List.length comparisons)
    (List.length with_different_rows);
  Printf.printf "%d do much less work, and %d do much more\n"
    (List.length with_less_work)
    (List.length with_more_work);
  List.iter
    (fun comparison ->
      Printf.printf "  %.1f times (%d to %d): %s\n" (work_ratio comparison)
        comparison.before.work comparison.after.work comparison.query)
    (List.take listed_query_count with_more_work);
  List.iter
    (fun { query; _ } -> Printf.printf "  different rows: %s\n" query)
    (List.take listed_query_count with_different_rows)

let () =
  match Sys.argv with
  | [| _; before_binary; after_binary |] ->
      (* The same queries every time. *)
      Random.init 1;
      let comparisons = compare_versions ~before_binary ~after_binary in
      print_report comparisons;
      if List.exists has_different_rows comparisons then exit 1
  | _ ->
      prerr_endline "usage: compare_work.exe <before-binary> <after-binary>";
      exit 2
