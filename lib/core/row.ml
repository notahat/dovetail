type attribute = {
  name : string;
  kind : Scalar.kind;
  qualifier : string option;
}

type kind = attribute list
type value = Scalar.value array
type t = { kind : kind; value : value }
type attribute_reference = { qualifier : string option; name : string }

(* Render an [attribute_reference] in dotted form (or bare, when unqualified)
   for inclusion in error messages. *)
let attribute_reference_to_string = function
  | { qualifier = Some qualifier; name } -> qualifier ^ "." ^ name
  | { qualifier = None; name } -> name

let has_same_attribute (row_kind : kind) (attribute : attribute) =
  List.exists
    (fun (candidate : attribute) ->
      candidate.qualifier = attribute.qualifier
      && candidate.name = attribute.name)
    row_kind

let reference_of_attribute (attribute : attribute) : attribute_reference =
  { qualifier = attribute.qualifier; name = attribute.name }

let attribute_name_to_string attribute =
  attribute_reference_to_string (reference_of_attribute attribute)

(* Walk [row_kind], pairing each attribute with its zero-based position and
   keeping the ones whose name matches [name]. *)
let attributes_with_position_matching_name (row_kind : kind) name =
  let rec scan position attributes =
    match attributes with
    | [] -> []
    | (attribute : attribute) :: rest when attribute.name = name ->
        (position, attribute) :: scan (position + 1) rest
    | _ :: rest -> scan (position + 1) rest
  in
  scan 0 row_kind

let rec repeated_bare_names (row_kind : kind) =
  match row_kind with
  | [] -> []
  | attribute :: rest ->
      let has_same_name (other : attribute) = other.name = attribute.name in
      let others = List.filter (fun other -> not (has_same_name other)) rest in
      if List.exists has_same_name rest then
        attribute.name :: repeated_bare_names others
      else repeated_bare_names others

let kind_of_attribute_values attribute_values : kind =
  List.map
    (fun ((reference : attribute_reference), value) : attribute ->
      {
        name = reference.name;
        kind =
          (match value with
          | Scalar.None -> Scalar.Optional Bool
          | Int64 _ | String _ | Bool _ | Uuid _ -> Scalar.kind_of value);
        qualifier = reference.qualifier;
      })
    attribute_values

let requalify_kind ~qualifier (row_kind : kind) =
  match repeated_bare_names row_kind with
  | name :: _ -> Error (Printf.sprintf "collision on %S" name)
  | [] ->
      Ok
        (List.map
           (fun (attribute : attribute) ->
             { attribute with qualifier = Some qualifier })
           row_kind)

(* The message for a [reference] that names no attribute. *)
let unknown_attribute_message reference =
  Printf.sprintf "unknown attribute %S"
    (attribute_reference_to_string reference)

let find_attribute (row_kind : kind) reference =
  let name_matches =
    attributes_with_position_matching_name row_kind reference.name
  in
  let matching =
    match reference.qualifier with
    | None -> name_matches
    | Some required_qualifier ->
        List.filter
          (fun (_position, (attribute : attribute)) ->
            attribute.qualifier = Some required_qualifier)
          name_matches
  in
  match (matching, reference.qualifier) with
  | [ result ], _ -> Ok result
  | [], _ -> Error (unknown_attribute_message reference)
  | _ :: _ :: _, Some _ ->
      (* A qualifier+name combination is unique within any row kind we
         construct: scans tag every attribute with the table's qualifier,
         cross-product/join preserve the input qualifiers, and typecheck
         rejects a cross product whose sides share an attribute. Hitting this
         arm means an upstream operator produced a row kind that breaks
         that invariant. *)
      assert false
  | _ :: _ :: _, None ->
      let qualified_names =
        List.map
          (fun (_position, attribute) -> attribute_name_to_string attribute)
          matching
      in
      Error
        ("ambiguous: "
        ^ String.concat " or " (List.map (Printf.sprintf "%S") qualified_names)
        )

type scoped_attribute = { depth : int; position : int; attribute : attribute }

(* Whether any attribute of [row_kind] is called [name], whatever its
   qualifier. *)
let has_attribute_named name (row_kind : kind) =
  List.exists (fun (attribute : attribute) -> attribute.name = name) row_kind

let has_qualifier qualifier (row_kind : kind) =
  List.exists
    (fun (attribute : attribute) -> attribute.qualifier = Some qualifier)
    row_kind

(* [reference] resolved against the row at [depth], [row_kind]. *)
let find_at_depth ~depth row_kind reference =
  Result.map
    (fun (position, attribute) -> { depth; position; attribute })
    (find_attribute row_kind reference)

(* A bare [reference] resolved against the innermost row only. When that row
   has no attribute of that name, an enclosing row having one changes the error
   to say how to reach it. *)
let find_bare_in_scope ~innermost ~enclosing reference =
  if
    (not (has_attribute_named reference.name innermost))
    && List.exists (has_attribute_named reference.name) enclosing
  then
    Error
      (Printf.sprintf
         "unknown attribute %S; qualify it to refer to an enclosing row"
         reference.name)
  else find_at_depth ~depth:0 innermost reference

(* A [reference] qualified with [qualifier], resolved against the innermost
   row of [scope] that has that qualifier. *)
let find_qualified_in_scope ~qualifier scope reference =
  let rec walk depth = function
    | [] -> Error (unknown_attribute_message reference)
    | row_kind :: enclosing ->
        if has_qualifier qualifier row_kind then
          find_at_depth ~depth row_kind reference
        else walk (depth + 1) enclosing
  in
  walk 0 scope

let find_in_scope scope reference =
  match (reference.qualifier, scope) with
  | None, innermost :: enclosing ->
      find_bare_in_scope ~innermost ~enclosing reference
  | None, [] -> Error (unknown_attribute_message reference)
  | Some qualifier, _ -> find_qualified_in_scope ~qualifier scope reference
