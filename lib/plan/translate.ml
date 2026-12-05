open Dovetail_core

(* Match a column reference against the scanned table's primary-key column.
   [table_qualifier] is the qualifier the table's columns have: its new one if
   it's renamed, or its name if not. A bare reference matches if its name is
   the PK column's name; a qualified one must also have [table_qualifier]. *)
let column_is_primary_key ~table_qualifier ~primary_key_name
    (reference : Row.column_reference) =
  reference.name = primary_key_name
  &&
  match reference.qualifier with
  | None -> true
  | Some qualifier -> qualifier = table_qualifier

(* If [kind] has a single-column [Int64] primary key, return the PK column's
   name. Composite keys, missing keys, and non-[Int64] keys all yield [None] --
   the conditions under which IndexLookup folding declines. *)
let single_int64_primary_key (kind : Relation.kind) =
  match Relation.primary_key_fields kind with
  | [ (_position, { kind = Int64; name; _ }) ] -> Some name
  | _ -> None

(* Recognise [predicate] as a PK-equality with an [Int64] literal and pull
   the literal out. Both [pk = K] and [K = pk] match. The column reference
   may be bare or qualified with [table_qualifier]; any other qualifier is a
   non-match. *)
let try_primary_key_equality_literal ~table_qualifier ~primary_key_name
    (predicate : Logical.t Expression.t) =
  match predicate with
  | Compare
      { left = Column reference; operator = Equal; right = Literal (Int64 key) }
    when column_is_primary_key ~table_qualifier ~primary_key_name reference ->
      Some key
  | Compare
      { left = Literal (Int64 key); operator = Equal; right = Column reference }
    when column_is_primary_key ~table_qualifier ~primary_key_name reference ->
      Some key
  | _ -> None

(* Walk [conjuncts] in order looking for the first PK-equality with an
   [Int64] literal. If found, return the literal key plus the remaining
   conjuncts (with the matching one removed, order otherwise preserved).
   Two PK-equalities in the same conjunction are handled the simple way:
   the first is folded into the lookup, the rest stay in the residual --
   the runtime [Filter] will then evaluate them against the fetched row,
   which is correct even when the constants disagree. *)
let partition_primary_key_conjunct ~table_qualifier ~primary_key_name conjuncts
    =
  let rec walk before = function
    | [] -> None
    | conjunct :: after -> (
        match
          try_primary_key_equality_literal ~table_qualifier ~primary_key_name
            conjunct
        with
        | Some key -> Some (key, List.rev_append before after)
        | None -> walk (conjunct :: before) after)
  in
  walk [] conjuncts

(* If [input] is just a table, return its name, along with its new qualifier
   if it's renamed. *)
let scanned_table (input : Logical.t) =
  match input with
  | Scan { table } -> Some (table, None)
  | Requalify { input = Scan { table }; qualifier } ->
      Some (table, Some qualifier)
  | _ -> None

(* The row kind of [plan]'s rows, worked out only when forced. A predicate
   over [plan] is translated with it, to mark its subqueries. *)
let lazy_row_kind ~catalog plan = lazy (Physical.kind_of ~catalog plan).row_kind

(* [input] filtered by the conjuncts left over from a rewrite, or [input]
   itself if there are none. [translate_predicate] turns them into a physical
   expression, given the row kind they're evaluated against: [input]'s. *)
let filter_by ~translate_predicate ~catalog conjuncts (input : Physical.t) :
    Physical.t =
  match Expression.build_conjunction conjuncts with
  | None -> input
  | Some predicate ->
      Filter
        {
          input;
          predicate =
            translate_predicate
              ~row_kind:(lazy_row_kind ~catalog input)
              predicate;
        }

(* Rewrite rule: collapse [Restrict (input, predicate)] into an [IndexLookup]
   when [input] is a table, renamed or not, and [predicate] contains an
   equality between the table's [Int64] primary key and a literal. A renamed
   table's lookup is wrapped in a [Requalify]. Any other conjuncts go in a
   [Filter] above that, because they use the new qualifier. Returns [None]
   when any precondition fails (not a table, no catalog entry, composite or
   non-[Int64] PK, no PK-equality conjunct); the caller then falls back to a
   [Filter] over the translated input. [translate_predicate] is as for
   [filter_by]. *)
let rewrite_point_lookup ~translate_predicate ~catalog ~input ~predicate =
  match scanned_table input with
  | None -> None
  | Some (table, new_qualifier) -> (
      match Option.bind (catalog table) single_int64_primary_key with
      | None -> None
      | Some primary_key_name -> (
          let table_qualifier = Option.value new_qualifier ~default:table in
          let conjuncts = Expression.flatten_conjunction predicate in
          match
            partition_primary_key_conjunct ~table_qualifier ~primary_key_name
              conjuncts
          with
          | None -> None
          | Some (key, residual_conjuncts) ->
              let table_lookup = Physical.IndexLookup { table; key } in
              let lookup =
                match new_qualifier with
                | None -> table_lookup
                | Some qualifier ->
                    Physical.Requalify { input = table_lookup; qualifier }
              in
              Some
                (filter_by ~translate_predicate ~catalog residual_conjuncts
                   lookup)))

(* True if [reference] names one of [side]'s own columns. A qualified name for
   an enclosing row isn't one, and neither is a column of the join's other
   side. Raises [Failure] as [Physical.kind_of] does if the catalog doesn't
   know a table [side] reads. *)
let side_has_column ~catalog side reference =
  let side_kind = Physical.kind_of ~catalog side in
  Result.is_ok (Row.find_field side_kind.row_kind reference)

(* A side of a join that an indexed join could use as its inner: a table with
   a single-column [Int64] primary key, the qualifier that renames it, if
   there is one, and the predicate that then filters it, if there is one. *)
type inner_candidate = {
  table : string;
  primary_key_name : string;
  inner_qualifier : string option;
  inner_predicate : Physical.expression option;
}

(* [side] as an inner candidate, if it's a full scan of a suitable table, with
   at most a rename over that and a filter over both. Matching the translated
   side rules out one whose restrict became an [IndexLookup]: it's cheaper to
   look up that one row than to probe the table for every outer row. A filter
   with a subquery that runs once per row is ruled out too: as an inner
   predicate it would run once per probe that hits, which can be far more
   often than once per row of the table. *)
let inner_candidate ~catalog (side : Physical.t) =
  let runs_once (subquery : Physical.subquery) = subquery.runs = Once in
  let unfiltered_side, inner_predicate =
    match side with
    | Filter { input; predicate }
      when List.for_all runs_once (Expression.subqueries predicate) ->
        (input, Some predicate)
    | _ -> (side, None)
  in
  let candidate table inner_qualifier =
    Option.bind (catalog table) single_int64_primary_key
    |> Option.map (fun primary_key_name ->
        { table; primary_key_name; inner_qualifier; inner_predicate })
  in
  match unfiltered_side with
  | FullScan { table } -> candidate table None
  | Requalify { input = FullScan { table }; qualifier } ->
      candidate table (Some qualifier)
  | _ -> None

(* [candidate], unless a predicate filters it. *)
let only_unfiltered candidate =
  match candidate with
  | Some { inner_predicate = None; _ } -> candidate
  | Some { inner_predicate = Some _; _ } | None -> None

(* True if [reference] names the primary key of [candidate]. A renamed table's
   key has its new qualifier: in a subquery, the table's own name can mean an
   enclosing row instead.

   The rewrite requires qualified references: a bare column couldn't be
   reliably attributed to a side of the cross product without resolving
   against a combined schema, and the canonical join queries already
   produce qualified references from the parser. *)
let column_references_candidate_primary_key candidate
    (reference : Row.column_reference) =
  let qualifier =
    Option.value candidate.inner_qualifier ~default:candidate.table
  in
  reference.qualifier = Some qualifier
  && reference.name = candidate.primary_key_name

(* Recognise [predicate] as a column-on-column equality where exactly one
   side is the candidate inner's PK column. Returns the *other* column
   reference, which becomes the outer's probe key. Returns [None] when
   neither or both sides match -- "both" rules out a self-join equality
   like [users.id = users.id]. Called once per conjunct by the partition
   walk below, so [predicate] here is always a single conjunct. *)
let try_join_pk_column_equality candidate (predicate : Logical.t Expression.t) =
  match predicate with
  | Compare
      {
        left = Column left_reference;
        operator = Equal;
        right = Column right_reference;
      } ->
      let left_is_pk =
        column_references_candidate_primary_key candidate left_reference
      in
      let right_is_pk =
        column_references_candidate_primary_key candidate right_reference
      in
      if left_is_pk && not right_is_pk then Some right_reference
      else if right_is_pk && not left_is_pk then Some left_reference
      else None
  | _ -> None

(* Everything the indexed-join rewrite needs in order to emit the operator:
   the chosen outer's physical sub-plan, the chosen inner, the outer's probe
   column, the inner's position in the original [CrossProduct], and the
   conjuncts left over after the equality has been absorbed. *)
type indexed_join_match = {
  outer : Physical.t;
  inner : inner_candidate;
  outer_key_column : Row.column_reference;
  inner_position : [ `Left | `Right ];
  residual_conjuncts : Logical.t Expression.t list;
}

(* Match a single conjunct against the left/right candidates, applying
   the "both sides of the equality match" tiebreaker (prefer right as
   inner). [left] and [right] are the two sides already translated.
   Returns the chosen outer's physical sub-plan, the chosen
   inner, the outer's probe column, and the inner's logical position --
   the match-without-residual that the partition walker assembles into
   the full [indexed_join_match] record.

   A candidate matches only when the probe column is one of the other
   side's own columns, as [has_column] reports. The column could instead
   belong to the inner table itself ([orders.id = orders.user_id]) or, in
   a subquery, to an enclosing row; the outer side has no value for it
   either way. *)
let try_match_conjunct ~left ~right ~left_candidate ~right_candidate ~has_column
    conjunct =
  let try_candidate candidate ~outer =
    match candidate with
    | None -> None
    | Some inner -> (
        match try_join_pk_column_equality inner conjunct with
        | Some outer_key_column when has_column outer outer_key_column ->
            Some (inner, outer_key_column)
        | Some _ | None -> None)
  in
  match
    ( try_candidate left_candidate ~outer:right,
      try_candidate right_candidate ~outer:left )
  with
  | Some _, Some (inner, outer_key_column) ->
      Some (left, inner, outer_key_column, `Right)
  | Some (inner, outer_key_column), None ->
      Some (right, inner, outer_key_column, `Left)
  | None, Some (inner, outer_key_column) ->
      Some (left, inner, outer_key_column, `Right)
  | None, None -> None

(* Walk [conjuncts] left-to-right; the first conjunct that matches a
   candidate's PK is folded into the indexed join, with the remaining
   conjuncts becoming the residual (order otherwise preserved). Sibling
   to [partition_primary_key_conjunct] -- the structure is identical;
   only the per-conjunct match predicate differs. *)
let partition_join_pk_conjunct ~left ~right ~left_candidate ~right_candidate
    ~has_column conjuncts =
  let rec walk before = function
    | [] -> None
    | conjunct :: after -> (
        match
          try_match_conjunct ~left ~right ~left_candidate ~right_candidate
            ~has_column conjunct
        with
        | Some (outer, inner, outer_key_column, inner_position) ->
            Some
              {
                outer;
                inner;
                outer_key_column;
                inner_position;
                residual_conjuncts = List.rev_append before after;
              }
        | None -> walk (conjunct :: before) after)
  in
  walk [] conjuncts

(* Rewrite rule: collapse [Restrict (CrossProduct(left, right), predicate)]
   into an [IndexedNestedLoopJoin] (optionally wrapped in a [Filter] for
   the residual conjuncts) when one side is an [inner_candidate] and
   [predicate] contains a column-on-column equality naming its PK and one of
   the other side's columns. Returns [None] when no such match is found;
   the caller then falls back to [NestedLoopJoin] with the original
   predicate.

   Three layered choices when more than one shape qualifies. An unfiltered
   inner wins over a filtered one, whichever conjuncts they match: streaming
   the filtered side means probing only for the rows that pass its filter,
   where the other way round scans the whole unfiltered side. Then, across
   conjuncts, left-to-right order wins. Then, within a single conjunct that
   names both candidates' PKs (e.g. [a.id = b.id] with both having PK
   [id]), the tiebreaker prefers the right side as the inner so the
   outer side preserves the logical [CrossProduct]'s column order.
   [left] and [right] are the sides already translated, so each is
   translated only once however the match goes. [translate_predicate] is as
   for [filter_by]. *)
let rewrite_indexed_nested_loop_join ~translate_predicate ~catalog ~left ~right
    ~predicate =
  let left_candidate = inner_candidate ~catalog left in
  let right_candidate = inner_candidate ~catalog right in
  let has_column = side_has_column ~catalog in
  let find_match ~left_candidate ~right_candidate =
    partition_join_pk_conjunct ~left ~right ~left_candidate ~right_candidate
      ~has_column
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
      {
        outer;
        inner = { table; inner_qualifier; inner_predicate; _ };
        outer_key_column;
        inner_position;
        residual_conjuncts;
      } ->
      let join =
        Physical.IndexedNestedLoopJoin
          {
            outer;
            inner_table = table;
            inner_qualifier;
            inner_predicate;
            outer_key_column;
            inner_position;
          }
      in
      Some (filter_by ~translate_predicate ~catalog residual_conjuncts join)

(* Recognise [conjunct] as an equality between a column of [left] and a
   column of [right], written either way round. Returns the left side's
   column, then the right side's. *)
let try_hash_join_key ~catalog ~left ~right (conjunct : Logical.t Expression.t)
    =
  match conjunct with
  | Compare { left = Column first; operator = Equal; right = Column second } ->
      let belongs_to side reference = side_has_column ~catalog side reference in
      if belongs_to left first && belongs_to right second then
        Some (first, second)
      else if belongs_to left second && belongs_to right first then
        Some (second, first)
      else None
  | _ -> None

(* Walk [conjuncts] in order looking for the first one that can be a hash
   join's key. If found, return its two key columns plus the remaining
   conjuncts, in their order. *)
let partition_hash_join_key_conjunct ~catalog ~left ~right conjuncts =
  let rec walk before = function
    | [] -> None
    | conjunct :: after -> (
        match try_hash_join_key ~catalog ~left ~right conjunct with
        | Some key_columns ->
            Some (key_columns, List.rev_append before after)
        | None -> walk (conjunct :: before) after)
  in
  walk [] conjuncts

(* Rewrite rule: join [left] and [right], the sides already translated, with
   a [HashJoin] when [predicate] has an equality between a column of each
   side. The first such equality is the key, and any other conjuncts go in a
   [Filter] above the join, where they see the same combined row a nested
   loop's predicate would. Returns [None] when there's no such equality.
   [translate_predicate] is as for [filter_by]. *)
let rewrite_hash_join ~translate_predicate ~catalog ~left ~right ~predicate =
  match
    partition_hash_join_key_conjunct ~catalog ~left ~right
      (Expression.flatten_conjunction predicate)
  with
  | None -> None
  | Some ((left_key_column, right_key_column), residual_conjuncts) ->
      let join =
        Physical.HashJoin { left; right; left_key_column; right_key_column }
      in
      Some (filter_by ~translate_predicate ~catalog residual_conjuncts join)

(* Join [left] and [right], the sides already translated, keeping the pairs
   [predicate] holds for. Uses an indexed join if it can, then a hash join,
   and falls back to a nested loop. An indexed join comes first because it
   doesn't read its inner table at all, and without table sizes there's no
   telling when a hash join would do less work. *)
let translate_join ~translate_predicate ~catalog ~left ~right ~predicate :
    Physical.t =
  let try_rewrite rewrite =
    rewrite ~translate_predicate ~catalog ~left ~right ~predicate
  in
  match try_rewrite rewrite_indexed_nested_loop_join with
  | Some plan -> plan
  | None -> (
      match try_rewrite rewrite_hash_join with
      | Some plan -> plan
      | None ->
          let joined_row_kind =
            lazy_row_kind ~catalog (CrossProduct { left; right })
          in
          NestedLoopJoin
            {
              left;
              right;
              predicate = translate_predicate ~row_kind:joined_row_kind predicate;
            })

(* How often a subquery whose plan is [plan] needs to run, in an expression
   evaluated against rows of kind [row_kind]. It runs once unless one of its
   outer references names that row. [row_kind] is only forced if there are
   outer references to check. *)
let subquery_runs ~catalog ~row_kind plan : Physical.runs =
  match Outer_references.find ~catalog plan with
  | [] -> Once
  | outer_references ->
      let row_kind = Lazy.force row_kind in
      let names_the_row (reference : Row.column_reference) =
        Option.exists
          (fun qualifier -> Row.has_qualifier qualifier row_kind)
          reference.qualifier
      in
      if List.exists names_the_row outer_references then Once_per_row else Once

let rec translate_relation ~catalog (plan : Logical.t) : Physical.t =
  let translate_predicate = translate_predicate ~catalog in
  match plan with
  | Scan { table } -> FullScan { table }
  (* A join: must precede the general [Restrict] case below. *)
  | Restrict { input = CrossProduct { left; right }; predicate } ->
      translate_join ~translate_predicate ~catalog
        ~left:(translate_relation ~catalog left)
        ~right:(translate_relation ~catalog right)
        ~predicate
  (* Use a key lookup if [input] is a table and [predicate] gives its key;
     otherwise, filter [input]. *)
  | Restrict { input; predicate } -> (
      match
        rewrite_point_lookup ~translate_predicate ~catalog ~input ~predicate
      with
      | Some plan -> plan
      | None ->
          let input = translate_relation ~catalog input in
          Filter
            {
              input;
              predicate =
                translate_predicate
                  ~row_kind:(lazy_row_kind ~catalog input)
                  predicate;
            })
  | Project { input; columns } ->
      Project { input = translate_relation ~catalog input; columns }
  | CrossProduct { left; right } ->
      CrossProduct
        {
          left = translate_relation ~catalog left;
          right = translate_relation ~catalog right;
        }
  | Relation_literal { kind; rows } -> Relation_literal { kind; rows }
  | Insert { table; source } -> translate_insert ~catalog ~table ~source
  | Requalify { input; qualifier } ->
      Requalify { input = translate_relation ~catalog input; qualifier }
  | Type_op { input } -> Type_op { input = translate_relation ~catalog input }
  | Expression expression ->
      (* A whole query that is an expression is read outside any row. *)
      Expression (translate_predicate ~row_kind:(lazy []) expression)
  | Row_literal { fields } -> Row_literal { fields }
  | Relation_type_literal kind -> Relation_type_literal kind
  | Row_type_literal row_kind -> Row_type_literal row_kind
  | Drop_table { table_name } -> Drop_table { table_name }
  | Create_table { table_name; source } ->
      Create_table { table_name; source = translate_relation ~catalog source }
  | Tables -> Tables

(* [predicate] with its subqueries translated, each marked with how often it
   needs to run when [predicate] is evaluated against rows of kind
   [row_kind]. *)
and translate_predicate ~catalog ~row_kind predicate =
  Expression.map_subqueries
    (fun subquery : Physical.subquery ->
      let plan = translate_relation ~catalog subquery in
      { plan; runs = subquery_runs ~catalog ~row_kind plan })
    predicate

(* Translate the source; the target's existence and column / kind discipline
   are [Typecheck]'s responsibility, so there's nothing for Translate to
   re-validate here. *)
and translate_insert ~catalog ~table ~source : Physical.t =
  Insert { table; source = translate_relation ~catalog source }

let translate = translate_relation
