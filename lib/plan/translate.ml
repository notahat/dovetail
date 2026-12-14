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

(* If [kind] has a key storage can look up, by a [Key_lookup] or a
   [Key_lookup_join], return the key attribute's name. That's a single
   [Int64] or [Uuid] attribute. Any other key, or none, yields [None]. *)
let find_lookup_key (kind : Relation.kind) =
  match Relation.key_attributes kind with
  | [ (_position, { kind = Int64 | Uuid; name; _ }) ] -> Some name
  | _ -> None

(* Recognise [predicate] as a key-equality with a literal and pull the
   literal out. [Typecheck] has made sure the literal is of the key's kind.
   Both [key = K] and [K = key] match. The attribute reference may be bare or
   qualified with [table_qualifier]; any other qualifier is a non-match. *)
let try_key_equality_literal ~table_qualifier ~key_name
    (predicate : Logical.t Expression.t) =
  match predicate with
  | Compare
      {
        left = Attribute_reference reference;
        operator = Equal;
        right = Literal key;
      }
    when attribute_is_key ~table_qualifier ~key_name reference ->
      Some key
  | Compare
      {
        left = Literal key;
        operator = Equal;
        right = Attribute_reference reference;
      }
    when attribute_is_key ~table_qualifier ~key_name reference ->
      Some key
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
   new qualifier if it's renamed, and the key's name. *)
type keyed_scan = {
  table_name : string;
  new_qualifier : string option;
  key_name : string;
}

(* [plan] as a keyed scan, if it's a full scan, renamed or not, of a table
   that [find_lookup_key] finds a key for. *)
let keyed_scan ~find_table_kind plan =
  let* table_name, new_qualifier = scanned_table plan in
  let* kind = find_table_kind table_name in
  let* key_name = find_lookup_key kind in
  Some { table_name; new_qualifier; key_name }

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

(* Rewrite rule: restrict [input], already translated, with a [Key_lookup]
   when [input] is a full scan of a table, renamed or not, and [predicate]
   contains an equality between the table's key and a literal. A renamed
   table's lookup is wrapped in a [Requalify]. Any other conjuncts go in a
   [Filter] above that, because they use the new qualifier. Returns [None]
   when any precondition fails (not a full scan, no kind from
   [find_table_kind], no key that can be looked up, no key-equality
   conjunct); the caller then filters [input] instead. [translate_predicate]
   is as for [filter].

   With two key-equalities, the first becomes the lookup and the other stays
   in the [Filter], which checks it against the row found. That's correct
   even when the two keys disagree. *)
let rewrite_key_lookup ~translate_predicate ~find_table_kind ~input ~predicate =
  let* ({ table_name; new_qualifier; key_name } : keyed_scan) =
    keyed_scan ~find_table_kind input
  in
  let table_qualifier = Option.value new_qualifier ~default:table_name in
  let* key, residual_conjuncts =
    find_first_conjunct
      (try_key_equality_literal ~table_qualifier ~key_name)
      (Expression.flatten_conjunction predicate)
  in
  let table_lookup = Physical.Key_lookup { table_name; key } in
  let lookup =
    match new_qualifier with
    | None -> table_lookup
    | Some qualifier -> Physical.Requalify { input = table_lookup; qualifier }
  in
  Some
    (filter_by ~translate_predicate ~find_table_kind residual_conjuncts lookup)

(* True if [reference] names one of the attributes of a join side whose rows
   have [row_kind]. A qualified name for an enclosing row isn't one, and
   neither is an attribute of the join's other side. Forcing [row_kind] raises [Invalid_argument] as [Physical.relation_kind_of] does if [find_table_kind] doesn't know a table
   the side reads. *)
let has_attribute row_kind reference =
  Result.is_ok (Row.find_attribute (Lazy.force row_kind) reference)

(* A side of a join that a key lookup join could use as its inner: a table with
   a key that can be looked up, the qualifier that renames it, if there is
   one, and the predicate that then filters it, if there is one. *)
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
  let* ({ table_name; new_qualifier; key_name } : keyed_scan) =
    keyed_scan ~find_table_kind unfiltered_side
  in
  Some
    { table_name; key_name; inner_qualifier = new_qualifier; inner_predicate }

(* [candidate], unless a predicate filters it. *)
let only_unfiltered candidate =
  match candidate with
  | Some { inner_predicate = None; _ } -> candidate
  | Some { inner_predicate = Some _; _ } | None -> None

(* True if [reference] names the key of [candidate]. A renamed table's
   key has its new qualifier: in a subquery, the table's own name can mean an
   enclosing row instead.

   The rewrite requires qualified references: a bare attribute couldn't be
   reliably attributed to a side of the cross product without resolving
   against a combined row kind, and the canonical join queries already
   produce qualified references from the parser. *)
let attribute_references_candidate_key candidate
    (reference : Row.attribute_reference) =
  let qualifier =
    Option.value candidate.inner_qualifier ~default:candidate.table_name
  in
  reference.qualifier = Some qualifier && reference.name = candidate.key_name

(* Recognise [predicate] as an attribute-on-attribute equality where exactly one
   side is the candidate inner's key attribute. Returns the *other* attribute
   reference, which becomes the outer's probe key. Returns [None] when
   neither or both sides match -- "both" rules out a self-join equality
   like [users.id = users.id]. [predicate] is a single conjunct. *)
let try_join_key_attribute_equality candidate
    (predicate : Logical.t Expression.t) =
  match predicate with
  | Compare
      {
        left = Attribute_reference left_reference;
        operator = Equal;
        right = Attribute_reference right_reference;
      } ->
      let left_is_key =
        attribute_references_candidate_key candidate left_reference
      in
      let right_is_key =
        attribute_references_candidate_key candidate right_reference
      in
      if left_is_key && not right_is_key then Some right_reference
      else if right_is_key && not left_is_key then Some left_reference
      else None
  | _ -> None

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

(* Match a single conjunct against the left/right candidates. When both
   match, the right side is the inner, so the outer side keeps the logical
   [Cross_product]'s attribute order. [left] and [right] are the two sides
   already translated.

   A candidate matches only when the probe attribute is one of the other
   side's own attributes, whose rows have [left_row_kind] or [right_row_kind].
   The attribute could instead
   belong to the inner table itself ([orders.id = orders.user_id]) or, in
   a subquery, to an enclosing row; the outer side has no value for it
   either way. *)
let try_match_conjunct ~left ~right ~left_row_kind ~right_row_kind
    ~left_candidate ~right_candidate conjunct =
  let try_candidate candidate ~outer_row_kind =
    let* inner = candidate in
    let* outer_key_reference = try_join_key_attribute_equality inner conjunct in
    if has_attribute outer_row_kind outer_key_reference then
      Some (inner, outer_key_reference)
    else None
  in
  match try_candidate right_candidate ~outer_row_kind:left_row_kind with
  | Some (inner, outer_key_reference) ->
      Some { outer = left; inner; outer_key_reference; inner_position = `Right }
  | None ->
      try_candidate left_candidate ~outer_row_kind:right_row_kind
      |> Option.map (fun (inner, outer_key_reference) ->
          { outer = right; inner; outer_key_reference; inner_position = `Left })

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
            outer;
            inner_table_name = table_name;
            inner_qualifier;
            inner_predicate;
            outer_key_reference;
            inner_position;
          }
      in
      Some
        (filter_by ~translate_predicate ~find_table_kind residual_conjuncts join)

(* Recognise [conjunct] as an equality between an attribute of the left side,
   whose rows have [left_row_kind], and an attribute of the right side, whose
   rows have [right_row_kind], written either way round. Returns the left
   side's attribute, then the right side's. *)
let try_hash_join_attributes ~left_row_kind ~right_row_kind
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
      (try_hash_join_attributes
         ~left_row_kind:(lazy_row_kind ~find_table_kind left)
         ~right_row_kind:(lazy_row_kind ~find_table_kind right))
      (Expression.flatten_conjunction predicate)
  with
  | None -> None
  | Some ((left_join_reference, right_join_reference), residual_conjuncts) ->
      let join =
        Physical.Hash_join
          { left; right; left_join_reference; right_join_reference }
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
              left;
              right;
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
  let translate_predicate = translate_predicate ~find_table_kind in
  match plan with
  | Scan { table_name } -> Full_scan { table_name }
  (* A join: must precede the general [Restrict] case below. *)
  | Restrict { input = Cross_product { left; right }; predicate } ->
      translate_join ~translate_predicate ~find_table_kind
        ~left:(translate ~find_table_kind left)
        ~right:(translate ~find_table_kind right)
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
