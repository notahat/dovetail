open Dovetail_core

(* Chains steps that may find nothing: a rewrite gives up at the first step
   that returns [None]. *)
let ( let* ) = Option.bind

(* Whether [reference] is to the scanned table's attribute [attribute_name].
   [table_qualifier] is the qualifier the table's attributes have: its new one
   if it's renamed, or its name if not. A bare reference needs only the right
   name; a qualified one must also have [table_qualifier]. *)
let is_table_attribute ~table_qualifier ~attribute_name
    (reference : Row.attribute_reference) =
  reference.name = attribute_name
  &&
  match reference.qualifier with
  | None -> true
  | Some qualifier -> qualifier = table_qualifier

(* The operator that compares the same values as [operator] when they swap
   sides: [5 < id] is [id > 5]. *)
let swap_sides (operator : Expression.comparison_operator) :
    Expression.comparison_operator =
  match operator with
  | Equal -> Equal
  | Not_equal -> Not_equal
  | Less -> Greater
  | Less_equal -> Greater_equal
  | Greater -> Less
  | Greater_equal -> Less_equal

(* Recognise [conjunct] as a comparison of the attribute [attribute_name] with a
   literal. Returns the operator and the literal, as if the attribute were
   written first. [Typecheck] has made sure the literal is of the attribute's
   kind. The attribute may be bare or qualified with [table_qualifier]; any
   other qualifier is a non-match. *)
let try_literal_comparison ~table_qualifier ~attribute_name
    (conjunct : _ Expression.t) =
  match conjunct with
  | Compare
      { left = Attribute_reference reference; operator; right = Literal value }
    when is_table_attribute ~table_qualifier ~attribute_name reference ->
      Some (operator, value)
  | Compare
      { left = Literal value; operator; right = Attribute_reference reference }
    when is_table_attribute ~table_qualifier ~attribute_name reference ->
      Some (swap_sides operator, value)
  | _ -> None

(* If [plan] is a full scan of a table, return the table's name, along with
   its new qualifier if it's renamed. *)
let scanned_table (plan : Physical.t) =
  match plan with
  | Full_scan { table_name } -> Some (table_name, None)
  | Requalify { input = Full_scan { table_name }; qualifier } ->
      Some (table_name, Some qualifier)
  | _ -> None

type keyed_scan = {
  table_name : string;
  new_qualifier : string option;
  key_names : string list;
}

let keyed_scan ~find_table_kind plan =
  let* table_name, new_qualifier = scanned_table plan in
  let* kind = find_table_kind table_name in
  match Relation.key_names kind with
  | [] -> None
  | key_names -> Some { table_name; new_qualifier; key_names }

(* Find the range of rows that [conjuncts] ask for, among rows sorted by the
   attributes [key_names], in that order. Takes an equality for each attribute
   until one doesn't have any, and then limits on that one. If there are several
   equalities, or several limits on the same side, it uses the first one written,
   even if a later limit is tighter. Returns the range along with the conjuncts
   it doesn't cover. If no conjunct limits the first of [key_names], the range
   has no attributes, and covers every row. *)
let rec find_range ~table_qualifier key_names conjuncts :
    Attribute_range.t * _ Expression.t list =
  match key_names with
  | [] -> ({ equalities = []; limits = None }, conjuncts)
  | key_name :: other_names -> (
      let find_comparison operators conjuncts =
        Expression.find_first_conjunct
          (fun conjunct ->
            let* operator, value =
              try_literal_comparison ~table_qualifier ~attribute_name:key_name
                conjunct
            in
            if List.mem operator operators then Some (operator, value) else None)
          conjuncts
      in
      let find_limit ~included ~excluded conjuncts =
        match find_comparison [ included; excluded ] conjuncts with
        | None -> (None, conjuncts)
        | Some ((operator, value), conjuncts) ->
            let limit : Attribute_range.limit =
              { value; is_included = operator = included }
            in
            (Some limit, conjuncts)
      in
      match find_comparison [ Expression.Equal ] conjuncts with
      | Some ((_equal, value), conjuncts) ->
          let range, conjuncts =
            find_range ~table_qualifier other_names conjuncts
          in
          ( { range with equalities = (key_name, value) :: range.equalities },
            conjuncts )
      | None ->
          let lower, conjuncts =
            find_limit ~included:Greater_equal ~excluded:Greater conjuncts
          in
          let upper, conjuncts =
            find_limit ~included:Less_equal ~excluded:Less conjuncts
          in
          let limits : Attribute_range.limits option =
            if lower = None && upper = None then None
            else Some { attribute_name = key_name; lower; upper }
          in
          ({ equalities = []; limits }, conjuncts))

(* The qualifier that the attributes of [scan]'s table have. *)
let table_qualifier { table_name; new_qualifier; _ } =
  Option.value new_qualifier ~default:table_name

(* The scan that [input] is, as [keyed_scan] gives it, with the range of its key
   that [predicate] asks for, and the conjuncts the range doesn't cover, as
   [find_range] gives them. *)
let find_scan_range ~find_table_kind input predicate =
  let* scan = keyed_scan ~find_table_kind input in
  let range, residual_conjuncts =
    find_range ~table_qualifier:(table_qualifier scan) scan.key_names
      (Expression.flatten_conjunction predicate)
  in
  Some (scan, range, residual_conjuncts)

(* The first of [conjuncts] that's an equality between one of
   [indexed_attributes] and a literal, as the attribute's name and the value,
   with the other conjuncts. *)
let find_index_equality ~table_qualifier indexed_attributes conjuncts =
  let try_equality conjunct attribute_name =
    match try_literal_comparison ~table_qualifier ~attribute_name conjunct with
    | Some (Equal, value) -> Some (attribute_name, value)
    | Some _ | None -> None
  in
  Expression.find_first_conjunct
    (fun conjunct -> List.find_map (try_equality conjunct) indexed_attributes)
    conjuncts

(* [plan], renamed to have [new_qualifier] if there is one. *)
let requalify ~new_qualifier (plan : Physical.t) : Physical.t =
  match new_qualifier with
  | None -> plan
  | Some qualifier -> Requalify { input = plan; qualifier }

let use_key_lookup ~find_table_kind input predicate =
  let* { table_name; new_qualifier; key_names }, range, residual_conjuncts =
    find_scan_range ~find_table_kind input predicate
  in
  if List.compare_lengths range.equalities key_names <> 0 then None
  else
    let lookup =
      requalify ~new_qualifier
        (Key_lookup { table_name; key = range.equalities })
    in
    Some (lookup, residual_conjuncts)

(* An [Index_scan] for the rows of [scan]'s table that [predicate] asks for, with
   the conjuncts it doesn't cover, if [find_index_equality] finds one. *)
let use_index ~find_table ({ table_name; _ } as scan) predicate =
  let* { declaration; _ } : Table_summary.t = find_table table_name in
  let* (attribute_name, value), residual_conjuncts =
    find_index_equality ~table_qualifier:(table_qualifier scan)
      declaration.indexed_attributes
      (Expression.flatten_conjunction predicate)
  in
  Some
    ( Physical.Index_scan { table_name; attribute_name; value },
      residual_conjuncts )

(* A way to read only some of the rows of the scan [input], with the conjuncts of
   [predicate] that are left to check, or [None] if it has to be read in full.
   An equality on the start of the key comes first, then one on an index, then
   limits on the key alone. *)
let find_narrower_scan ~find_table input predicate =
  let* scan, range, residual_conjuncts =
    find_scan_range
      ~find_table_kind:(Table_summary.find_kind find_table)
      input predicate
  in
  let range_scan =
    if Attribute_range.attribute_names range = [] then None
    else
      Some
        ( Physical.Key_range_scan { table_name = scan.table_name; range },
          residual_conjuncts )
  in
  let index_scan () = use_index ~find_table scan predicate in
  let* narrower_scan, residual_conjuncts =
    if range.equalities <> [] then range_scan
    else
      match index_scan () with Some found -> Some found | None -> range_scan
  in
  Some
    ( requalify ~new_qualifier:scan.new_qualifier narrower_scan,
      residual_conjuncts )

let narrow_scan ~find_table (plan : Physical.t) : Physical.t =
  match plan with
  | Filter { input; predicate } -> (
      match find_narrower_scan ~find_table input predicate with
      | None -> plan
      | Some (scan, residual_conjuncts) -> (
          match Expression.build_conjunction residual_conjuncts with
          | None -> scan
          | Some predicate -> Filter { input = scan; predicate }))
  | _ -> plan
