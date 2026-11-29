module Plan = Dovetail_plan
module Expression = Dovetail_core.Expression
module Row = Dovetail_core.Row
module Scalar = Dovetail_core.Scalar
module Relation = Dovetail_core.Relation

(* The values of [arguments], which must all be positional. Fails, naming
   [function_name], on a named argument. *)
let unlabelled_arguments ~function_name (arguments : Ast.argument list) =
  List.map
    (fun (argument : Ast.argument) ->
      Option.iter
        (fun label ->
          failwith
            (Printf.sprintf "%s: unexpected argument %s:" function_name label))
        argument.label;
      argument.value)
    arguments

(* The values of [arguments], which must be [count] positional arguments.
   Fails, naming [function_name], on a named argument or a wrong count. *)
let positional_arguments ~function_name ~count arguments =
  let values = unlabelled_arguments ~function_name arguments in
  let actual_count = List.length values in
  if actual_count <> count then
    failwith
      (Printf.sprintf "%s: expected %d argument%s, got %d" function_name count
         (if count = 1 then "" else "s")
         actual_count);
  values

(* Fails on [as] where it can't be used, naming [context], the function whose
   argument it is. *)
let reject_as ~context =
  failwith
    (Printf.sprintf
       "%s: `as` is only allowed in project's list or on a relation" context)

(* The attribute [ast] names, in [project]'s list. *)
let lower_attribute (ast : Ast.t) : Row.column_reference =
  match ast with
  | Name name -> { qualifier = None; name }
  | Qualified_name { qualifier; name } -> { qualifier = Some qualifier; name }
  | Literal _ | Compare _ | And _ | Or _ | Not _ | Call _ | Row _ | Relation _
  | Positional_relation _ | Row_type _ | Relation_type _ | As _ ->
      failwith "project: expected an attribute name"

(* One item of [project]'s list: an attribute, optionally renamed with [as]. *)
let lower_projection_item (ast : Ast.t) : Plan.Projection.item =
  match ast with
  | As { value; name } ->
      { attribute = lower_attribute value; new_name = Some name }
  | _ -> { attribute = lower_attribute ast; new_name = None }

(* Fails on an attribute that appears twice in [attributes], qualifier and
   name alike. The message starts with [context], naming what holds the
   attributes. *)
let rec check_for_repeated_attributes ~context
    (attributes : Row.column_reference list) =
  match attributes with
  | [] -> ()
  | attribute :: rest ->
      if List.mem attribute rest then
        failwith
          (Printf.sprintf "%s: attribute %s appears twice" context
             (Row.format_column_reference attribute));
      check_for_repeated_attributes ~context rest

(* Fails on an attribute that appears twice in a row literal's [fields]. *)
let check_row_for_repeated_attributes (fields : Ast.field list) =
  check_for_repeated_attributes ~context:"row literal" (List.map fst fields)

let lower_row fields : Plan.Logical.t =
  check_row_for_repeated_attributes fields;
  Row_literal { fields }

(* [fields]' attributes in braces, as in [{id, users.name}]. *)
let describe_attributes (fields : Ast.field list) =
  let names =
    List.map
      (fun (attribute, _) -> Row.format_column_reference attribute)
      fields
  in
  "{" ^ String.concat ", " names ^ "}"

(* [row]'s values in the order of [first_row]'s attributes. Fails unless the
   two rows have the same attributes. Neither row may repeat an attribute. *)
let values_in_order_of ~first_row (row : Ast.field list) =
  let has_attribute_of_first_row (attribute, _) =
    List.mem_assoc attribute row
  in
  if
    List.length row <> List.length first_row
    || not (List.for_all has_attribute_of_first_row first_row)
  then
    failwith
      (Printf.sprintf
         "relation literal: rows have different attributes: %s and %s"
         (describe_attributes first_row)
         (describe_attributes row));
  List.map (fun (attribute, _) -> List.assoc attribute row) first_row

(* The field of a relation literal's type for [attribute], of type [kind]. *)
let heading_field (attribute : Row.column_reference) kind : Row.field =
  { qualifier = attribute.qualifier; name = attribute.name; kind }

(* The relation literal with [rows]. Its type comes from the first row: each
   attribute, in that row's order, with the type of its value. Every other
   row must have the same attributes, in any order, and its values are put in
   the first row's order. The relation has no key, since nothing marks one.
   Fails on rows with different attributes, or a repeated attribute within a
   row. Whether the values' types agree is checked later, by typecheck. *)
let lower_relation_literal (rows : Ast.field list list) : Plan.Logical.t =
  List.iter check_row_for_repeated_attributes rows;
  match rows with
  | [] -> assert false (* the parser requires at least one row *)
  | first_row :: _ ->
      let field (attribute, value) =
        heading_field attribute (Scalar.kind_of value)
      in
      Relation_literal
        {
          kind = { row_kind = List.map field first_row; refinements = [] };
          rows = List.map (values_in_order_of ~first_row) rows;
        }

(* The refinements for a relation whose key is [key_attributes], the
   attributes marked [key]: none when no attribute is marked.

   TODO(composite-pk): several marked attributes make one composite key, to
   match how the printer marks one. The design has no syntax for a composite
   key. *)
let key_refinements (key_attributes : Row.column_reference list) :
    Relation.refinement list =
  match key_attributes with
  | [] -> []
  | _ ->
      [
        Primary_key
          (List.map
             (fun (attribute : Row.column_reference) -> attribute.name)
             key_attributes);
      ]

(* The attributes of [heading] marked [key]. *)
let heading_key_attributes (heading : Ast.heading_attribute list) =
  List.filter_map
    (fun (heading_attribute : Ast.heading_attribute) ->
      if heading_attribute.is_key then Some heading_attribute.attribute
      else None)
    heading

(* The field of a positional relation literal's type for [heading_attribute],
   the heading's [index]th. Its type is the declared one, or else the type
   of the [first_row]'s value at [index]. Fails when neither is there, as in
   an empty relation with an untyped attribute. *)
let positional_heading_field ~first_row index
    (heading_attribute : Ast.heading_attribute) =
  let kind =
    match (heading_attribute.kind, first_row) with
    | Some kind, _ -> kind
    | None, Some row -> Scalar.kind_of (List.nth row index)
    | None, None ->
        failwith
          (Printf.sprintf
             "relation literal: an empty relation needs a type for %s"
             (Row.format_column_reference heading_attribute.attribute))
  in
  heading_field heading_attribute.attribute kind

(* The relation literal with [heading] and positional [rows], which may be
   empty. Each attribute's type is the declared one, or else that of its
   value in the first row. Fails on a repeated attribute in the heading, a
   row whose length differs from the heading's, or an untyped attribute with
   no rows to infer it from. Whether the values agree with the types is
   checked later, by typecheck. *)
let lower_positional_relation (heading : Ast.heading_attribute list) rows :
    Plan.Logical.t =
  let attributes =
    List.map
      (fun (heading_attribute : Ast.heading_attribute) ->
        heading_attribute.attribute)
      heading
  in
  check_for_repeated_attributes ~context:"relation literal" attributes;
  let attribute_count = List.length attributes in
  let check_length row =
    let value_count = List.length row in
    if value_count <> attribute_count then
      failwith
        (Printf.sprintf "relation literal: expected %d values per row, got %d"
           attribute_count value_count)
  in
  List.iter check_length rows;
  let first_row = List.nth_opt rows 0 in
  Relation_literal
    {
      kind =
        {
          row_kind = List.mapi (positional_heading_field ~first_row) heading;
          refinements = key_refinements (heading_key_attributes heading);
        };
      rows;
    }

(* The fields of a type with [attribute_types]. Fails, naming [context], on
   a repeated attribute. *)
let type_fields ~context (attribute_types : Ast.attribute_type list) =
  check_for_repeated_attributes ~context (List.map fst attribute_types);
  List.map
    (fun (attribute, kind) -> heading_field attribute kind)
    attribute_types

let lower_row_type attribute_types : Plan.Logical.t =
  Row_type_literal (type_fields ~context:"row type" attribute_types)

let lower_relation_type ~attribute_types ~key : Plan.Logical.t =
  Relation_type_literal
    {
      row_kind = type_fields ~context:"relation type" attribute_types;
      refinements = key_refinements key;
    }

(* Names the language gives a value of its own, which a table can't take. *)
let built_in_names = [ "tables" ]

(* The name of the table [ast] refers to, for an operator such as [insert]
   that changes a table. Only a bare name is a table reference; anything else
   fails, naming [context] and what [ast] is instead. Whether the table
   exists is checked later, by typecheck. *)
let lower_table_reference ~context (ast : Ast.t) =
  let got description =
    failwith
      (Printf.sprintf "%s: expected a table reference, got %s" context
         description)
  in
  match ast with
  | Name table_name -> table_name
  | Call { name = "type"; _ } | Row_type _ | Relation_type _ -> got "a type"
  | Call { name = "exists"; _ } -> got "an expression"
  | Call _ | Relation _ | Positional_relation _ -> got "a relation"
  | Row _ -> got "a row"
  | Qualified_name _ | Literal _ | Compare _ | And _ | Or _ | Not _ ->
      got "an expression"
  | As _ -> reject_as ~context

(* The expression [ast] means in an expression position, such as [restrict]'s
   predicate. A bare name is an attribute here, not a table, while
   [exists]'s argument is a relation. [context] names the function whose
   argument this is, for the error on any other call. *)
let rec lower_expression ~context (ast : Ast.t) : Plan.Logical.t Expression.t =
  match ast with
  | Name name -> Column { qualifier = None; name }
  | Qualified_name { qualifier; name } ->
      Column { qualifier = Some qualifier; name }
  | Literal value -> Literal value
  | Compare { left; operator; right } ->
      Compare
        {
          left = lower_expression ~context left;
          op = operator;
          right = lower_expression ~context right;
        }
  | And (left, right) ->
      And (lower_expression ~context left, lower_expression ~context right)
  | Or (left, right) ->
      Or (lower_expression ~context left, lower_expression ~context right)
  | Not operand -> Not (lower_expression ~context operand)
  | Call { name = "exists"; arguments } -> lower_exists arguments
  | Call { name; _ } ->
      failwith
        (Printf.sprintf "%s: expected an expression, got a call to %s" context
           name)
  | Row _ ->
      failwith (Printf.sprintf "%s: expected an expression, got a row" context)
  | Relation _ | Positional_relation _ ->
      failwith
        (Printf.sprintf "%s: expected an expression, got a relation" context)
  | Row_type _ | Relation_type _ ->
      failwith (Printf.sprintf "%s: expected an expression, got a type" context)
  | As _ -> reject_as ~context

(* A subquery, true when its relation has any rows. Whether the argument is
   read-only is checked later, by typecheck. *)
and lower_exists arguments : Plan.Logical.t Expression.t =
  match positional_arguments ~function_name:"exists" ~count:1 arguments with
  | [ subquery ] -> Exists (lower_relation ~context:"exists" subquery)
  | _ -> assert false (* positional_arguments checked the count *)

(* The plan [ast] means in a relation position. [as] there gives every
   attribute of the relation a new qualifier. [context] names the function
   whose argument this is, or ["query"] for a whole query, for the error on
   an expression. *)
and lower_relation ~context (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Name "tables" -> Tables { input = Catalog_source }
  | Name table_name -> Scan { table = table_name }
  | Call { name = "cross"; arguments } -> lower_cross arguments
  | Call { name = "restrict"; arguments } -> lower_restrict arguments
  | Call { name = "project"; arguments } -> lower_project arguments
  | Call { name = "join"; arguments } -> lower_join arguments
  | Call { name = "type"; arguments } -> lower_type arguments
  | Call { name = "insert"; arguments } -> lower_insert arguments
  | Call { name = "create"; arguments } -> lower_create arguments
  | Call { name = "drop"; arguments } -> lower_drop arguments
  | Call { name = "exists"; _ } ->
      failwith
        (Printf.sprintf "%s: expected a relation, got an expression" context)
  | Call { name; _ } -> failwith (Printf.sprintf "%s: no such function" name)
  | Row fields -> lower_row fields
  | Relation rows -> lower_relation_literal rows
  | Positional_relation { heading; rows } ->
      lower_positional_relation heading rows
  | Row_type attribute_types -> lower_row_type attribute_types
  | Relation_type { attribute_types; key } ->
      lower_relation_type ~attribute_types ~key
  | Qualified_name _ | Literal _ | Compare _ | And _ | Or _ | Not _ ->
      failwith
        (Printf.sprintf "%s: expected a relation, got an expression" context)
  | As { value; name } ->
      Requalify { input = lower_relation ~context value; qualifier = Some name }

and lower_cross arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"cross" ~count:2 arguments with
  | [ left; right ] ->
      CrossProduct
        {
          left = lower_relation ~context:"cross" left;
          right = lower_relation ~context:"cross" right;
        }
  | _ -> assert false (* positional_arguments checked the count *)

and lower_restrict arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"restrict" ~count:2 arguments with
  | [ input; predicate ] ->
      Restrict
        {
          input = lower_relation ~context:"restrict" input;
          predicate = lower_expression ~context:"restrict" predicate;
        }
  | _ -> assert false (* positional_arguments checked the count *)

and lower_project arguments : Plan.Logical.t =
  match unlabelled_arguments ~function_name:"project" arguments with
  | [] | [ _ ] -> failwith "project: expected at least one attribute"
  | input :: attributes ->
      Project
        {
          input = lower_relation ~context:"project" input;
          columns = List.map lower_projection_item attributes;
        }

(* A join is a cross product restricted by the [on:] predicate, as the
   plan has no join of its own. *)
and lower_join (arguments : Ast.argument list) : Plan.Logical.t =
  match arguments with
  | [
   { label = None; value = left };
   { label = None; value = right };
   { label = Some "on"; value = predicate };
  ] ->
      Restrict
        {
          input =
            CrossProduct
              {
                left = lower_relation ~context:"join" left;
                right = lower_relation ~context:"join" right;
              };
          predicate = lower_expression ~context:"join" predicate;
        }
  | _ -> failwith "join: expected join(left, right, on: predicate)"

and lower_type arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"type" ~count:1 arguments with
  | [ (Call { name = "type"; _ } | Row_type _ | Relation_type _) ] ->
      failwith "type: input is already a type"
  | [ input ] -> Type_op { input = lower_relation ~context:"type" input }
  | _ -> assert false (* positional_arguments checked the count *)

and lower_insert (arguments : Ast.argument list) : Plan.Logical.t =
  match arguments with
  | [
   { label = None; value = source }; { label = Some "into"; value = target };
  ] ->
      Insert
        {
          table = lower_table_reference ~context:"insert" target;
          source = lower_relation ~context:"insert" source;
        }
  | _ -> failwith "insert: expected insert(source, into: table)"

(* A create from a relation or a relation type. Typecheck works out the new
   table's type from either, so lowering doesn't tell them apart. Fails on a
   built-in name, which a table would be unreachable under. *)
and lower_create arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"create" ~count:2 arguments with
  | [ source; target ] ->
      let table_name = lower_table_reference ~context:"create" target in
      if List.mem table_name built_in_names then
        failwith (Printf.sprintf "create: `%s` is a built-in name" table_name);
      Create_table
        { table_name; source = lower_relation ~context:"create" source }
  | _ -> assert false (* positional_arguments checked the count *)

and lower_drop arguments : Plan.Logical.t =
  match positional_arguments ~function_name:"drop" ~count:1 arguments with
  | [ target ] ->
      Drop_table { table_name = lower_table_reference ~context:"drop" target }
  | _ -> assert false (* positional_arguments checked the count *)

let lower ast = lower_relation ~context:"query" ast
