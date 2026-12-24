open Dovetail_core

type t = { rows_read : float; rows_given : float }

(* The fraction of a table read by a scan of a range of its key, however many
   conditions limit the range. *)
let read_by_range = 1. /. 3.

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

let count_table_rows ~find_row_count table_name =
  match find_row_count table_name with
  | Some row_count -> float_of_int row_count
  | None ->
      invalid_arg
        (Printf.sprintf "Row_estimate.of_plan: unknown table %S" table_name)

(* The table whose attribute [reference] names in [plan]'s rows, with the
   attribute's bare name. Returns [None] if the attribute isn't straight from a
   table, or if there's a projection on the way, which could have renamed it. *)
let rec find_source ~find_table_kind (plan : Physical.t)
    (reference : Row.attribute_reference) =
  let find_source = find_source ~find_table_kind in
  let find_in_renamed ~qualifier input =
    match reference.qualifier with
    | Some written when written <> qualifier -> None
    | Some _ | None -> find_source input { reference with qualifier = None }
  in
  let find_in_either left right =
    match find_source left reference with
    | Some source -> Some source
    | None -> find_source right reference
  in
  match plan with
  | Full_scan { table_name }
  | Key_range_scan { table_name; range = _ }
  | Key_lookup { table_name; key = _ } -> (
      match find_table_kind table_name with
      | Some ({ row_kind; _ } : Relation.kind)
        when Result.is_ok (Row.find_attribute row_kind reference) ->
          Some (table_name, reference.name)
      | Some _ | None -> None)
  | Filter { input; predicate = _ } -> find_source input reference
  | Requalify { input; qualifier } -> find_in_renamed ~qualifier input
  | Cross_product { left; right }
  | Nested_loop_join { left; right; predicate = _ }
  | Hash_join { left; right; _ } ->
      find_in_either left right
  | Key_lookup_join { outer; inner_table_name; inner_qualifier; _ } -> (
      let inner : Physical.t = Full_scan { table_name = inner_table_name } in
      match inner_qualifier with
      | None -> find_in_either outer inner
      | Some qualifier ->
          find_in_either outer (Requalify { input = inner; qualifier }))
  | Project _ | Insert _ | Relation_literal _ | Row_literal _ | Create_table _
  | Drop_table _ | Tables | Expression _ | Relation_type_literal _
  | Row_type_literal _ | Type_of _ ->
      None

(* The names of the attributes of [table_name]'s key, or [None] if
   [find_table_kind] doesn't know the table. *)
let find_key_names ~find_table_kind table_name =
  find_table_kind table_name
  |> Option.map (fun kind ->
      List.map
        (fun (reference : Row.attribute_reference) -> reference.name)
        (Relation.key_references kind))

(* The table that [references], attributes of [plan]'s rows, are the whole key
   of. Returns [None] if there isn't one. *)
let find_table_keyed_by ~find_table_kind plan references =
  match List.map (find_source ~find_table_kind plan) references with
  | Some (table_name, _) :: _ as sources ->
      let is_a_source key_name =
        List.mem (Some (table_name, key_name)) sources
      in
      let key_names = find_key_names ~find_table_kind table_name in
      if Option.fold ~none:false ~some:(List.for_all is_a_source) key_names then
        Some table_name
      else None
  | None :: _ | [] -> None

(* How many rows of [inner_table_name] each row of [outer] finds by [key], when
   [key] is only the start of the table's key. *)
let count_rows_found ~find_table_kind ~find_row_count ~outer ~inner_table_name
    key =
  let count_table_rows = count_table_rows ~find_row_count in
  let inner_row_count = count_table_rows inner_table_name in
  match find_table_keyed_by ~find_table_kind outer (List.map snd key) with
  (* Each inner row has at most one match in that table, so this is how many
     each of the table's rows has on average. *)
  | Some table_name ->
      inner_row_count /. Float.max 1. (count_table_rows table_name)
  | None ->
      inner_row_count
      *. kept_by ~equality_count:(List.length key) ~other_count:0

let rec of_plan ~find_table_kind ~find_row_count (plan : Physical.t) =
  let of_plan = of_plan ~find_table_kind ~find_row_count in
  match plan with
  | Full_scan { table_name } ->
      let row_count = count_table_rows ~find_row_count table_name in
      { rows_read = row_count; rows_given = row_count }
  | Key_range_scan { table_name; range } ->
      let row_count = count_table_rows ~find_row_count table_name in
      {
        rows_read = row_count *. read_by_range;
        rows_given = row_count *. kept_by_range range;
      }
  | Key_lookup _ -> { rows_read = 1.; rows_given = 1. }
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
  | Key_lookup_join { outer; inner_table_name; inner_predicate; key; _ } ->
      let is_whole_key =
        find_key_names ~find_table_kind inner_table_name
        = Some (List.map fst key)
      in
      (* A lookup by the whole key finds at most one row, and reading that is
         part of the lookup. *)
      let found_per_lookup, read_per_lookup =
        if is_whole_key then (1., 1.)
        else
          let row_count =
            count_rows_found ~find_table_kind ~find_row_count ~outer
              ~inner_table_name key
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
  | Relation_literal { rows; kind = _ } ->
      { rows_read = 0.; rows_given = float_of_int (List.length rows) }
  (* An insert's source can be a single row. *)
  | Row_literal _ -> { rows_read = 0.; rows_given = 1. }
  | Insert { source; table_name = _ } -> of_plan source
  | Create_table { source; _ } -> { (of_plan source) with rows_given = 1. }
  | Drop_table _ -> { rows_read = 0.; rows_given = 1. }
  (* The number of tables isn't known here, but it's likely to be small. *)
  | Tables -> { rows_read = 0.; rows_given = 1. }
  (* None of these give rows. *)
  | Expression _ | Relation_type_literal _ | Row_type_literal _ | Type_of _ ->
      assert false
