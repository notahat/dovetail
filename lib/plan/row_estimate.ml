open Dovetail_core

type t = { rows_read : float; rows_given : float }

(* The fraction of a table read by a scan of a range of its key, however many
   conditions limit the range. *)
let read_by_range = 1. /. 3.

(* The fraction of a table read by an index scan. *)
let read_by_index = 1. /. 3.

(* The fraction of rows that meet an equality, and that meet any other
   condition. *)
let kept_by_equality = 0.01
let kept_by_other_condition = 0.1

(* The fraction of rows that meet [equality_count] equalities and
   [other_count] other conditions. *)
let kept_by ~equality_count ~other_count =
  (kept_by_equality ** float_of_int equality_count)
  *. (kept_by_other_condition ** float_of_int other_count)

(* The fraction of rows that meet [predicate]. *)
let kept_by_predicate predicate =
  let is_equality = function
    | Expression.Compare { operator = Equal; _ } -> true
    | _ -> false
  in
  let equalities, others =
    List.partition is_equality (Expression.flatten_conjunction predicate)
  in
  kept_by ~equality_count:(List.length equalities)
    ~other_count:(List.length others)

(* The fraction of rows that are in [range]. *)
let kept_by_range ({ equalities; limits } : Attribute_range.t) =
  let limit_count =
    match limits with
    | None -> 0
    | Some { lower; upper; _ } ->
        List.length (Option.to_list lower) + List.length (Option.to_list upper)
  in
  kept_by ~equality_count:(List.length equalities) ~other_count:limit_count

let count_table_rows ~find_table table_name =
  match find_table table_name with
  | Some ({ row_count; _ } : Table_summary.t) ->
      float_of_int (Lazy.force row_count)
  | None ->
      invalid_arg
        (Printf.sprintf "Row_estimate.of_plan: unknown table %S" table_name)

(* How many rows of [inner_table_name] each row of [outer] finds by [key], when
   [key] is only the start of the table's key. Each inner row has at most one
   match in the table that [key] is the whole key of, so on average a row of that
   table has as many as there are inner rows for each of its rows. *)
let count_rows_found ~find_table ~outer ~inner_table_name key =
  let count_table_rows = count_table_rows ~find_table in
  match Key_origin.find_table_keyed_by ~find_table outer (List.map snd key) with
  | Some table_name ->
      count_table_rows inner_table_name
      /. Float.max 1. (count_table_rows table_name)
  (* [Join_choice] doesn't make such a join. *)
  | None -> assert false

let rec of_plan ~find_table (plan : Physical.t) =
  let of_plan = of_plan ~find_table in
  match plan with
  | Full_scan { table_name } ->
      let row_count = count_table_rows ~find_table table_name in
      { rows_read = row_count; rows_given = row_count }
  | Key_range_scan { table_name; range } ->
      let row_count = count_table_rows ~find_table table_name in
      {
        rows_read = row_count *. read_by_range;
        rows_given = row_count *. kept_by_range range;
      }
  | Key_lookup _ -> { rows_read = 1.; rows_given = 1. }
  | Index_scan { table_name; _ } ->
      let row_count = count_table_rows ~find_table table_name in
      {
        rows_read = row_count *. read_by_index;
        rows_given = row_count *. kept_by_equality;
      }
  | Filter { input; predicate } ->
      let input = of_plan input in
      {
        input with
        rows_given = input.rows_given *. kept_by_predicate predicate;
      }
  | Project { input; items = _ } | Requalify { input; qualifier = _ } ->
      of_plan input
  | Cross_product { left; right } ->
      let left = of_plan left and right = of_plan right in
      {
        rows_read = left.rows_read +. right.rows_read;
        rows_given = left.rows_given *. right.rows_given;
      }
  | Nested_loop_join { left; right; predicate } ->
      let pairs = of_plan (Cross_product { left; right }) in
      {
        pairs with
        rows_given = pairs.rows_given *. kept_by_predicate predicate;
      }
  | Hash_join { left; right; _ } ->
      let left = of_plan left and right = of_plan right in
      {
        rows_read = left.rows_read +. right.rows_read;
        rows_given = Float.max left.rows_given right.rows_given;
      }
  | Lookup_join
      { outer; inner_table_name; inner_predicate; lookup = By_key key; _ } ->
      let is_whole_key =
        match (find_table inner_table_name : Table_summary.t option) with
        | Some { declaration; _ } ->
            Relation.key_names declaration.kind = List.map fst key
        | None -> false
      in
      (* A lookup by the whole key finds at most one row, and reading that is
         part of the lookup. *)
      let found_per_lookup, read_per_lookup =
        if is_whole_key then (1., 1.)
        else
          let row_count =
            count_rows_found ~find_table ~outer ~inner_table_name key
          in
          (row_count, 1. +. row_count)
      in
      let kept_by_inner_predicate =
        Option.fold ~none:1. ~some:kept_by_predicate inner_predicate
      in
      let outer = of_plan outer in
      {
        rows_read = outer.rows_read +. (outer.rows_given *. read_per_lookup);
        rows_given =
          outer.rows_given *. found_per_lookup *. kept_by_inner_predicate;
      }
  (* Currently, [Join_choice] doesn't make such a join. *)
  | Lookup_join { lookup = By_index _; _ } -> assert false
  | Relation_literal { rows; kind = _ } ->
      { rows_read = 0.; rows_given = float_of_int (List.length rows) }
  (* An insert's source can be a single row. *)
  | Row_literal _ -> { rows_read = 0.; rows_given = 1. }
  | Insert { source; table_name = _ } -> of_plan source
  | Create_table { source; _ } -> { (of_plan source) with rows_given = 1. }
  | Create_index _ | Drop_table _ -> { rows_read = 0.; rows_given = 1. }
  (* The number of tables isn't known here, but it's likely to be small. *)
  | Tables -> { rows_read = 0.; rows_given = 1. }
  (* None of these give rows. *)
  | Expression _ | Relation_type_literal _ | Row_type_literal _ | Type_of _ ->
      assert false
