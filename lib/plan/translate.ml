open Dovetail_core

(* Chains steps that may find nothing: a rewrite gives up at the first step
   that returns [None]. *)
let ( let* ) = Option.bind

(* Match an attribute reference against the scanned table's key attribute.
   [table_qualifier] is the qualifier the table's attributes have: its new
   one if it's renamed, or its name if not. A bare reference matches if its
   name is the key attribute's name; a qualified one must also have
   [table_qualifier]. *)
let attribute_is_key ~table_qualifier ~key_name
    (reference : Row.attribute_reference) =
  reference.name = key_name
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

(* Recognise [conjunct] as a comparison of the key attribute [key_name] with a
   literal. Returns the operator and the literal, as if the attribute were
   written first. [Typecheck] has made sure the literal is of the attribute's
   kind. The attribute may be bare or qualified with [table_qualifier]; any
   other qualifier is a non-match. *)
let try_literal_comparison ~table_qualifier ~key_name
    (conjunct : _ Expression.t) =
  match conjunct with
  | Compare
      { left = Attribute_reference reference; operator; right = Literal value }
    when attribute_is_key ~table_qualifier ~key_name reference ->
      Some (operator, value)
  | Compare
      { left = Literal value; operator; right = Attribute_reference reference }
    when attribute_is_key ~table_qualifier ~key_name reference ->
      Some (swap_sides operator, value)
  | _ -> None

(* Find the first of [conjuncts] that [try_match] recognises. Returns what
   [try_match] gave for it, along with the other conjuncts in their order, or
   [None] if it recognises none. Each rewrite uses this to pick the conjunct
   it folds into its operator, leaving the rest for a [Filter] above. *)
let find_first_conjunct try_match conjuncts =
  let rec walk before = function
    | [] -> None
    | conjunct :: after -> (
        match try_match conjunct with
        | Some matched -> Some (matched, List.rev_append before after)
        | None -> walk (conjunct :: before) after)
  in
  walk [] conjuncts

(* If [plan] is a full scan of a table, return the table's name, along with
   its new qualifier if it's renamed. *)
let scanned_table (plan : Physical.t) =
  match plan with
  | Full_scan { table_name } -> Some (table_name, None)
  | Requalify { input = Full_scan { table_name }; qualifier } ->
      Some (table_name, Some qualifier)
  | _ -> None

(* The row kind of [plan]'s rows, worked out only when forced. A predicate
   over [plan] is translated with it, to mark its subqueries. *)
let lazy_row_kind ~find_table_kind plan =
  lazy (Physical.relation_kind_of ~find_table_kind plan).row_kind

(* A full scan of a table whose rows can be looked up by key: the table, its
   new qualifier if it's renamed, and the names of the key's attributes, in
   declared order. There's always at least one. *)
type keyed_scan = {
  table_name : string;
  new_qualifier : string option;
  key_names : string list;
}

(* [plan] as a keyed scan, if it's a full scan, renamed or not, of a table
   that [find_table_kind] knows, and whose kind has a key. *)
let keyed_scan ~find_table_kind plan =
  let* table_name, new_qualifier = scanned_table plan in
  let* kind = find_table_kind table_name in
  match Relation.key_attributes kind with
  | [] -> None
  | key_attributes ->
      let key_names =
        List.map
          (fun (_position, (attribute : Row.attribute)) -> attribute.name)
          key_attributes
      in
      Some { table_name; new_qualifier; key_names }

(* Find the range of rows that [conjuncts] ask for, among rows sorted by the
   attributes [key_names], in that order. Takes an equality for each attribute
   until one doesn't have any, and then limits on that one. If there are several
   equalities, or several limits on the same side, it uses the first one written,
   even if a later limit is tighter. Returns the range along with the conjuncts it
   doesn't cover. If no conjunct limits the first of [key_names], the range has
   no attributes, and covers every row. *)
let rec find_range ~table_qualifier key_names conjuncts :
    Attribute_range.t * _ Expression.t list =
  match key_names with
  | [] -> ({ equalities = []; limits = None }, conjuncts)
  | key_name :: other_names -> (
      let find_comparison operators conjuncts =
        find_first_conjunct
          (fun conjunct ->
            let* operator, value =
              try_literal_comparison ~table_qualifier ~key_name conjunct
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

(* The scan that [input] is, as [keyed_scan] gives it, with the range of its key
   that [predicate] asks for, and the conjuncts the range doesn't cover, as
   [find_range] gives them. *)
let find_scan_range ~find_table_kind input predicate =
  let* scan = keyed_scan ~find_table_kind input in
  let range, residual_conjuncts =
    find_range
      ~table_qualifier:
        (Option.value scan.new_qualifier ~default:scan.table_name)
      scan.key_names
      (Expression.flatten_conjunction predicate)
  in
  Some (scan, range, residual_conjuncts)

(* [input] filtered by the logical [predicate]. [translate_predicate] turns
   [predicate] into a physical expression, given the row kind it's evaluated
   against: [input]'s. *)
let filter ~translate_predicate ~find_table_kind predicate (input : Physical.t)
    : Physical.t =
  Filter
    {
      input;
      predicate =
        translate_predicate
          ~row_kind:(lazy_row_kind ~find_table_kind input)
          predicate;
    }

(* [input] filtered by the conjuncts left over from a rewrite, or [input]
   itself if there are none. [translate_predicate] is as for [filter]. *)
let filter_by ~translate_predicate ~find_table_kind conjuncts input =
  match Expression.build_conjunction conjuncts with
  | None -> input
  | Some predicate ->
      filter ~translate_predicate ~find_table_kind predicate input

(* [plan], renamed to have [new_qualifier] if there is one. *)
let requalify ~new_qualifier (plan : Physical.t) : Physical.t =
  match new_qualifier with
  | None -> plan
  | Some qualifier -> Requalify { input = plan; qualifier }

(* Rewrite rule: restrict [input], already translated, with a [Key_lookup]
   when [input] is a full scan of a table, renamed or not, and [predicate]
   contains an equality between each of the key's attributes and a literal. A
   renamed table's lookup is wrapped in a [Requalify]. Any other conjuncts go in
   a [Filter] above that, because they use the new qualifier. Returns [None]
   when any precondition fails (not a full scan, no kind from
   [find_table_kind], no key, no equality for one of the key's attributes); the
   caller then filters [input] instead. [translate_predicate] is as for
   [filter].

   With two equalities for one key attribute, the lookup uses the first and the
   other stays in the [Filter], which checks it against the row found. That's
   correct even when the two disagree. *)
let rewrite_key_lookup ~translate_predicate ~find_table_kind ~input ~predicate =
  let* { table_name; new_qualifier; key_names }, range, residual_conjuncts =
    find_scan_range ~find_table_kind input predicate
  in
  if List.compare_lengths range.equalities key_names <> 0 then None
  else
    let lookup =
      requalify ~new_qualifier
        (Key_lookup { table_name; key = range.equalities })
    in
    Some
      (filter_by ~translate_predicate ~find_table_kind residual_conjuncts lookup)

(* Rewrite rule: read only a range of a table, if [plan] is a filter over a full
   scan of one, renamed or not, and the filter limits the start of its key. Any
   conjuncts the range doesn't cover stay in the [Filter]. Gives back any other
   [plan] as it is.

   A side of a join must not have this done to it until the join is chosen, or
   the side couldn't be a key lookup join's inner. *)
let use_key_range ~find_table_kind (plan : Physical.t) : Physical.t =
  match plan with
  | Filter { input; predicate } -> (
      match find_scan_range ~find_table_kind input predicate with
      | Some ({ table_name; new_qualifier; _ }, range, residual_conjuncts)
        when Attribute_range.attribute_names range <> [] -> (
          let scan =
            requalify ~new_qualifier (Key_range_scan { table_name; range })
          in
          match Expression.build_conjunction residual_conjuncts with
          | None -> scan
          | Some predicate -> Filter { input = scan; predicate })
      | _ -> plan)
  | _ -> plan

(* True if [reference] names one of the attributes of a join side whose rows
   have [row_kind]. A qualified name for an enclosing row isn't one, and
   neither is an attribute of the join's other side. Forcing [row_kind] raises
   [Invalid_argument] as [Physical.relation_kind_of] does if [find_table_kind]
   doesn't know a table the side reads. *)
let has_attribute row_kind reference =
  Result.is_ok (Row.find_attribute (Lazy.force row_kind) reference)

(* Recognise [conjunct] as an equality between an attribute of the left side,
   whose rows have [left_row_kind], and an attribute of the right side, whose
   rows have [right_row_kind], written either way round. Returns the left
   side's attribute, then the right side's.

   Asking the row kinds, rather than comparing qualifiers, means a bare name
   works too. Typecheck has rejected a bare name that both sides have. *)
let try_join_equality ~left_row_kind ~right_row_kind
    (conjunct : Logical.t Expression.t) =
  match conjunct with
  | Compare
      {
        left = Attribute_reference first;
        operator = Equal;
        right = Attribute_reference second;
      } ->
      if
        has_attribute left_row_kind first && has_attribute right_row_kind second
      then Some (first, second)
      else if
        has_attribute left_row_kind second && has_attribute right_row_kind first
      then Some (second, first)
      else None
  | _ -> None

(* A side of a join that a key lookup join could use as its inner: a table with
   a key of one attribute, the qualifier that renames it, if there is one, and
   the predicate that then filters it, if there is one. *)
type inner_candidate = {
  table_name : string;
  key_name : string;
  inner_qualifier : string option;
  inner_predicate : Physical.expression option;
}

(* [side] as an inner candidate, if it's a full scan of a suitable table, with
   at most a rename over that and a filter over both. Matching the translated
   side rules out one whose restrict became a [Key_lookup]: it's cheaper to
   look up that one row than to probe the table for every outer row. A filter
   with a subquery that runs once per row is ruled out too: as an inner
   predicate it would run once per probe that hits, which can be far more
   often than once per row of the table. *)
let inner_candidate ~find_table_kind (side : Physical.t) =
  let runs_once (subquery : Physical.subquery) = subquery.runs = Once in
  let unfiltered_side, inner_predicate =
    match side with
    | Filter { input; predicate }
      when List.for_all runs_once (Expression.subqueries predicate) ->
        (input, Some predicate)
    | _ -> (side, None)
  in
  let* ({ table_name; new_qualifier; key_names } : keyed_scan) =
    keyed_scan ~find_table_kind unfiltered_side
  in
  match key_names with
  | [ key_name ] ->
      Some
        {
          table_name;
          key_name;
          inner_qualifier = new_qualifier;
          inner_predicate;
        }
  (* TODO(composite-key-join): look rows up by a key of several attributes, which
     takes an equality for each one. Such a join is a [Hash_join] for now. The
     common joins are to a table whose key is one attribute. *)
  | _ -> None

(* [candidate], unless a predicate filters it. *)
let only_unfiltered candidate =
  match candidate with
  | Some { inner_predicate = None; _ } -> candidate
  | Some { inner_predicate = Some _; _ } | None -> None

(* What the key-lookup-join rewrite needs from the conjunct it folds in to emit
   the operator: the chosen outer's physical sub-plan, the chosen inner, the
   outer's probe attribute, and the inner's position in the original
   [Cross_product]. *)
type key_lookup_join_match = {
  outer : Physical.t;
  inner : inner_candidate;
  outer_key_reference : Row.attribute_reference;
  inner_position : [ `Left | `Right ];
}

(* True if [reference] is [candidate]'s key. [reference] must already be known to
   name an attribute of the candidate's side, so its qualifier, if it has one,
   is the candidate's. *)
let names_key candidate (reference : Row.attribute_reference) =
  reference.name = candidate.key_name

(* Match a single conjunct against the left/right candidates: it matches if
   it's an equality between the sides, and one of its attributes is its side's
   key. When both are, the right side is the inner, so the outer side keeps the
   logical [Cross_product]'s attribute order. [left] and [right] are the two
   sides already translated, whose rows have [left_row_kind] and
   [right_row_kind]. *)
let try_match_conjunct ~left ~right ~left_row_kind ~right_row_kind
    ~left_candidate ~right_candidate conjunct =
  let* left_reference, right_reference =
    try_join_equality ~left_row_kind ~right_row_kind conjunct
  in
  match (left_candidate, right_candidate) with
  | _, Some inner when names_key inner right_reference ->
      Some
        {
          outer = left;
          inner;
          outer_key_reference = left_reference;
          inner_position = `Right;
        }
  | Some inner, _ when names_key inner left_reference ->
      Some
        {
          outer = right;
          inner;
          outer_key_reference = right_reference;
          inner_position = `Left;
        }
  | _ -> None

(* Rewrite rule: collapse [Restrict (Cross_product(left, right), predicate)]
   into a [Key_lookup_join] (optionally wrapped in a [Filter] for
   the residual conjuncts) when one side is an [inner_candidate] and
   [predicate] contains an attribute-on-attribute equality naming its key and
   one of the other side's attributes. Returns [None] when no such match is
   found, so the caller can try another kind of join.

   Three layered choices when more than one shape qualifies. An unfiltered
   inner wins over a filtered one, whichever conjuncts they match: streaming
   the filtered side means probing only for the rows that pass its filter,
   where the other way round scans the whole unfiltered side. Then, across
   conjuncts, left-to-right order wins. Then, within a single conjunct that
   names both candidates' keys (e.g. [a.id = b.id] with both having key
   [id]), the tiebreaker prefers the right side as the inner so the
   outer side preserves the logical [Cross_product]'s attribute order.
   [left] and [right] are the sides already translated, so each is
   translated only once however the match goes. [translate_predicate] is as
   for [filter]. *)
let rewrite_key_lookup_join ~translate_predicate ~find_table_kind ~left ~right
    ~predicate =
  let left_candidate = inner_candidate ~find_table_kind left in
  let right_candidate = inner_candidate ~find_table_kind right in
  let left_row_kind = lazy_row_kind ~find_table_kind left in
  let right_row_kind = lazy_row_kind ~find_table_kind right in
  let find_match ~left_candidate ~right_candidate =
    find_first_conjunct
      (try_match_conjunct ~left ~right ~left_row_kind ~right_row_kind
         ~left_candidate ~right_candidate)
      (Expression.flatten_conjunction predicate)
  in
  let unfiltered_match =
    find_match
      ~left_candidate:(only_unfiltered left_candidate)
      ~right_candidate:(only_unfiltered right_candidate)
  in
  let chosen_match =
    match unfiltered_match with
    | Some _ -> unfiltered_match
    | None -> find_match ~left_candidate ~right_candidate
  in
  match chosen_match with
  | None -> None
  | Some
      ( {
          outer;
          inner = { table_name; inner_qualifier; inner_predicate; _ };
          outer_key_reference;
          inner_position;
        },
        residual_conjuncts ) ->
      let join =
        Physical.Key_lookup_join
          {
            outer = use_key_range ~find_table_kind outer;
            inner_table_name = table_name;
            inner_qualifier;
            inner_predicate;
            outer_key_reference;
            inner_position;
          }
      in
      Some
        (filter_by ~translate_predicate ~find_table_kind residual_conjuncts join)

(* Rewrite rule: join [left] and [right], the sides already translated, with
   a [Hash_join] when [predicate] has an equality between an attribute of each
   side. The first such equality is the key, and any other conjuncts go in a
   [Filter] above the join, where they see the same combined row a nested
   loop's predicate would. Returns [None] when there's no such equality.
   [translate_predicate] is as for [filter]. *)
let rewrite_hash_join ~translate_predicate ~find_table_kind ~left ~right
    ~predicate =
  match
    find_first_conjunct
      (try_join_equality
         ~left_row_kind:(lazy_row_kind ~find_table_kind left)
         ~right_row_kind:(lazy_row_kind ~find_table_kind right))
      (Expression.flatten_conjunction predicate)
  with
  | None -> None
  | Some ((left_join_reference, right_join_reference), residual_conjuncts) ->
      let join =
        Physical.Hash_join
          {
            left = use_key_range ~find_table_kind left;
            right = use_key_range ~find_table_kind right;
            left_join_reference;
            right_join_reference;
          }
      in
      Some
        (filter_by ~translate_predicate ~find_table_kind residual_conjuncts join)

(* Join [left] and [right], the sides already translated, keeping the pairs
   [predicate] holds for. Uses a key lookup join if it can, then a hash join,
   and falls back to a nested loop. A key lookup join comes first because it
   doesn't read its inner table at all, and without table sizes there's no
   telling when a hash join would do less work. *)
let translate_join ~translate_predicate ~find_table_kind ~left ~right ~predicate
    : Physical.t =
  let try_rewrite rewrite =
    rewrite ~translate_predicate ~find_table_kind ~left ~right ~predicate
  in
  match try_rewrite rewrite_key_lookup_join with
  | Some plan -> plan
  | None -> (
      match try_rewrite rewrite_hash_join with
      | Some plan -> plan
      | None ->
          let joined_row_kind =
            lazy_row_kind ~find_table_kind (Cross_product { left; right })
          in
          Nested_loop_join
            {
              left = use_key_range ~find_table_kind left;
              right = use_key_range ~find_table_kind right;
              predicate =
                translate_predicate ~row_kind:joined_row_kind predicate;
            })

(* How often a subquery whose plan is [plan] needs to run, in an expression
   evaluated against rows of kind [row_kind]. It runs once unless one of its
   outer references names that row. [row_kind] is only forced if there are
   outer references to check. *)
let subquery_runs ~find_table_kind ~row_kind plan : Physical.runs =
  match Outer_references.find ~find_table_kind plan with
  | [] -> Once
  | outer_references ->
      let row_kind = Lazy.force row_kind in
      let names_the_row (reference : Row.attribute_reference) =
        Option.exists
          (fun qualifier -> Row.has_qualifier qualifier row_kind)
          reference.qualifier
      in
      if List.exists names_the_row outer_references then Once_per_row else Once

(* [entries] as single attributes of [input]. [find_table_kind] is consulted for [input]'s kind only when an entry asks for every attribute with a
   qualifier, so a projection of named attributes translates without one. *)
let expand_projection ~find_table_kind input entries : Projection.t =
  let input_row_kind = lazy_row_kind ~find_table_kind input in
  List.concat_map
    (fun (entry : Projection.entry) ->
      match entry with
      | Item item -> [ item ]
      | Every_attribute_of _ ->
          Projection.expand (Lazy.force input_row_kind) [ entry ])
    entries

let rec translate ~find_table_kind (plan : Logical.t) : Physical.t =
  use_key_range ~find_table_kind
    (translate_without_key_range ~find_table_kind plan)

(* [plan] translated, but if it's a restrict that could read a range of a table,
   it's left as a [Filter] over the [Full_scan]. A join's sides are translated
   with this, so that it can choose how to use them first. *)
and translate_without_key_range ~find_table_kind (plan : Logical.t) : Physical.t
    =
  let translate_predicate = translate_predicate ~find_table_kind in
  match plan with
  | Scan { table_name } -> Full_scan { table_name }
  (* A join: must precede the general [Restrict] case below. *)
  | Restrict { input = Cross_product { left; right }; predicate } ->
      translate_join ~translate_predicate ~find_table_kind
        ~left:(translate_without_key_range ~find_table_kind left)
        ~right:(translate_without_key_range ~find_table_kind right)
        ~predicate
  (* Use a key lookup if [input] is a table and [predicate] gives its key;
     otherwise, filter [input]. *)
  | Restrict { input; predicate } -> (
      let input = translate ~find_table_kind input in
      match
        rewrite_key_lookup ~translate_predicate ~find_table_kind ~input
          ~predicate
      with
      | Some plan -> plan
      | None -> filter ~translate_predicate ~find_table_kind predicate input)
  | Project { input; entries } ->
      let input = translate ~find_table_kind input in
      Project
        { input; items = expand_projection ~find_table_kind input entries }
  | Cross_product { left; right } ->
      Cross_product
        {
          left = translate ~find_table_kind left;
          right = translate ~find_table_kind right;
        }
  | Relation_literal { kind; rows } -> Relation_literal { kind; rows }
  | Insert { table_name; source } ->
      Insert { table_name; source = translate ~find_table_kind source }
  | Requalify { input; qualifier } ->
      Requalify { input = translate ~find_table_kind input; qualifier }
  | Type_of { input } -> Type_of { input = translate ~find_table_kind input }
  | Expression expression ->
      (* A whole query that is an expression is read outside any row. *)
      Expression (translate_predicate ~row_kind:(lazy []) expression)
  | Row_literal { attribute_values } -> Row_literal { attribute_values }
  | Relation_type_literal kind -> Relation_type_literal kind
  | Row_type_literal row_kind -> Row_type_literal row_kind
  | Drop_table { table_name } -> Drop_table { table_name }
  | Create_table { table_name; source; generated_attribute } ->
      Create_table
        {
          table_name;
          source = translate ~find_table_kind source;
          generated_attribute;
        }
  | Tables -> Tables

(* [predicate] with its subqueries translated, each marked with how often it
   needs to run when [predicate] is evaluated against rows of kind
   [row_kind]. *)
and translate_predicate ~find_table_kind ~row_kind predicate =
  Expression.map_subqueries
    (fun subquery : Physical.subquery ->
      let plan = translate ~find_table_kind subquery in
      { plan; runs = subquery_runs ~find_table_kind ~row_kind plan })
    predicate
