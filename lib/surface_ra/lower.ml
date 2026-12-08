module Plan = Dovetail_plan
open Dovetail_core

(* The values of [arguments], which must all be positional. Fails, naming
   [function_name], on a named argument. *)
let unlabelled_arguments ~function_name (arguments : Ast.argument list) =
  List.map
    (fun (argument : Ast.argument) ->
      Option.iter
        (fun label ->
          failwith
            (Printf.sprintf "%s: unexpected named argument %S" function_name
               label))
        argument.label;
      argument.value)
    arguments

(* Fails because [function_name] was given [values] rather than [count]
   arguments. *)
let fail_argument_count ~function_name ~count values =
  failwith
    (Printf.sprintf "%s: expected %d argument%s, got %d" function_name count
       (if count = 1 then "" else "s")
       (List.length values))

(* The value of [arguments], which must be one positional argument. Fails,
   naming [function_name], on a named argument or a wrong count. *)
let one_argument ~function_name arguments =
  match unlabelled_arguments ~function_name arguments with
  | [ value ] -> value
  | values -> fail_argument_count ~function_name ~count:1 values

(* The values of [arguments], which must be two positional arguments, in the
   order written. Fails, naming [function_name], on a named argument or a
   wrong count. *)
let two_arguments ~function_name arguments =
  match unlabelled_arguments ~function_name arguments with
  | [ first; second ] -> (first, second)
  | values -> fail_argument_count ~function_name ~count:2 values

(* Fails on [as] where it can't be used, naming [context], the function whose
   argument it is. *)
let reject_as ~context =
  failwith
    (Printf.sprintf
       "%s: `as` is only allowed in project's list or on a relation" context)

(* What [ast] gives. A call is what its function gives: [exists] and [only]
   give an expression, [type] a type, and any other function a relation.
   [value as name] is whatever [value] is. A bare name is an expression here,
   though a relation position reads it as a table. *)
let rec category (ast : Ast.t) =
  match ast with
  | Name _ | Qualified_name _ | Literal _ | Compare _ | And _ | Or _ | Not _
  | In _ | Default _
  | Call { name = "exists" | "only"; _ } ->
      `Expression
  | Call { name = "type"; _ } | Row_type _ | Relation_type _ -> `Type
  | Call _ | Relation _ | Positional_relation _ -> `Relation
  | Row _ -> `Row
  | As { value; _ } -> category value

(* What [ast] is, with its article, as in "a row", for an error naming what
   was found where something else was expected. *)
let describe ast =
  match category ast with
  | `Expression -> "an expression"
  | `Type -> "a type"
  | `Relation -> "a relation"
  | `Row -> "a row"

(* Fails because [ast] isn't [expected], as in "a relation", naming
   [context], the function whose argument [ast] is. *)
let fail_expected ~context ~expected ast =
  failwith
    (Printf.sprintf "%s: expected %s, got %s" context expected (describe ast))

(* The attribute [ast] names, in [project]'s list. [function_name] is how
   the user spelled [project], for the error. *)
let lower_attribute ~function_name (ast : Ast.t) : Row.attribute_reference =
  match ast with
  | Name name -> { qualifier = None; name }
  | Qualified_name { qualifier; name } -> { qualifier = Some qualifier; name }
  | _ -> failwith (function_name ^ ": expected an attribute name")

(* One item of [project]'s list: an attribute, optionally renamed with [as].
   [function_name] is as for [lower_attribute]. *)
let lower_projection_item ~function_name (ast : Ast.t) : Plan.Projection.item =
  match ast with
  | As { value; name } ->
      { reference = lower_attribute ~function_name value; new_name = Some name }
  | _ -> { reference = lower_attribute ~function_name ast; new_name = None }

(* Fails on an attribute that appears twice in [attributes], qualifier and
   name alike. The message starts with [context], naming what holds the
   attributes. *)
let rec check_for_repeated_attributes ~context
    (references : Row.attribute_reference list) =
  match references with
  | [] -> ()
  | reference :: rest ->
      if List.mem reference rest then
        failwith
          (Printf.sprintf "%s: attribute %S appears twice" context
             (Row.format_attribute_reference reference));
      check_for_repeated_attributes ~context rest

(* Fails, naming [context], on an attribute that appears twice in a row's
   [attribute_values]. *)
let check_row_for_repeated_attributes ~context
    (attribute_values : Ast.attribute_value list) =
  check_for_repeated_attributes ~context (List.map fst attribute_values)

let lower_row attribute_values : Plan.Logical.t =
  check_row_for_repeated_attributes ~context:"row literal" attribute_values;
  Row_literal { attribute_values }

(* [attribute_values]' attributes in braces, as in [{id, users.name}]. *)
let describe_attributes (attribute_values : Ast.attribute_value list) =
  let names =
    List.map
      (fun (reference, _) -> Row.format_attribute_reference reference)
      attribute_values
  in
  "{" ^ String.concat ", " names ^ "}"

(* [row]'s values in the order of [first_row]'s attributes. Fails unless the
   two rows have the same attributes. Neither row may repeat an attribute. *)
let values_in_order_of ~first_row (row : Ast.attribute_value list) =
  let has_attribute_of_first_row (reference, _) =
    List.mem_assoc reference row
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
  List.map (fun (reference, _) -> List.assoc reference row) first_row

(* The attribute of a relation literal's type for [reference], of type
   [kind]. *)
let attribute_with_kind (reference : Row.attribute_reference) kind :
    Row.attribute =
  { qualifier = reference.qualifier; name = reference.name; kind }

(* The type a relation literal's attribute gets from its [values], one from
   each row: the type of its first value other than [none], made optional
   when any value is [none]. [None] when every value is [none], so there's
   no type to give. Whether the other values have the same type is checked
   later, by typecheck. *)
let attribute_kind_of_values (values : Scalar.value list) : Scalar.kind option =
  match List.find_opt (fun value -> value <> Scalar.None) values with
  | None -> None
  | Some present ->
      let kind = Scalar.kind_of present in
      if List.mem Scalar.None values then Some (Optional kind) else Some kind

(* The values in the [index]th attribute of [rows]. *)
let values_at_position rows index =
  List.map (fun row -> List.nth row index) rows

(* The relation literal with [rows]. Its attributes are the first row's, in
   that row's order, each with the type its values give, as
   {!attribute_kind_of_values} says. Every other row must have the same
   attributes, in any order, and its values are put in the first row's
   order. The relation has no key, since nothing marks one. Fails on rows
   with different attributes, a repeated attribute within a row, or an
   attribute whose every value is [none]. *)
let lower_relation_literal (rows : Ast.attribute_value list list) :
    Plan.Logical.t =
  List.iter (check_row_for_repeated_attributes ~context:"relation literal") rows;
  match rows with
  | [] -> assert false (* the parser requires at least one row *)
  | first_row :: _ ->
      let ordered_rows = List.map (values_in_order_of ~first_row) rows in
      let attribute_of_entry index ((reference : Row.attribute_reference), _) =
        match
          attribute_kind_of_values (values_at_position ordered_rows index)
        with
        | Some kind -> attribute_with_kind reference kind
        | None ->
            failwith
              (Printf.sprintf
                 "relation literal: %S needs a type, since every value is \
                  none; write the relation with a heading that gives one"
                 (Row.format_attribute_reference reference))
      in
      Relation_literal
        {
          kind =
            {
              row_kind = List.mapi attribute_of_entry first_row;
              refinements = [];
            };
          rows = ordered_rows;
        }

(* The refinements for a relation whose key is [key_references], the
   attributes marked [key]: none when no attribute is marked.

   TODO(composite-key): several marked attributes make one composite key, to
   match how the printer marks one. The design has no syntax for a composite
   key. *)
let key_refinements (key_references : Row.attribute_reference list) :
    Relation.refinement list =
  match key_references with [] -> [] | _ -> [ Key key_references ]

(* The attribute of a positional relation literal's type for
   [heading_attribute], the heading's [index]th. Its type is the declared
   one, or else the type its values in [rows] give, as
   {!attribute_kind_of_values} says. Fails when neither gives one: an empty
   relation with an untyped attribute, or one whose every value is [none]. *)
let positional_attribute_with_kind ~rows index
    (heading_attribute : Ast.heading_attribute) =
  let attribute_name =
    Row.format_attribute_reference heading_attribute.reference
  in
  let kind =
    match (heading_attribute.kind, rows) with
    | Some kind, _ -> kind
    | None, [] ->
        failwith
          (Printf.sprintf
             "relation literal: an empty relation needs a type for %S"
             attribute_name)
    | None, _ :: _ -> (
        match attribute_kind_of_values (values_at_position rows index) with
        | Some kind -> kind
        | None ->
            failwith
              (Printf.sprintf
                 "relation literal: %S needs a type in the heading, since \
                  every value is none"
                 attribute_name))
  in
  attribute_with_kind heading_attribute.reference kind

(* The relation literal with [heading], [key] and positional [rows], which
   may be empty. Each attribute's type is the declared one, or else the one
   its values give. Fails on a repeated attribute in the heading, a row whose
   length differs from the heading's, or an untyped attribute whose values
   give no type. Whether the values agree with the types is checked later,
   by typecheck. *)
let lower_positional_relation (heading : Ast.heading_attribute list) ~key rows :
    Plan.Logical.t =
  let references =
    List.map
      (fun (heading_attribute : Ast.heading_attribute) ->
        heading_attribute.reference)
      heading
  in
  check_for_repeated_attributes ~context:"relation literal" references;
  let attribute_count = List.length references in
  let check_length row =
    let value_count = List.length row in
    if value_count <> attribute_count then
      failwith
        (Printf.sprintf "relation literal: expected %d values per row, got %d"
           attribute_count value_count)
  in
  List.iter check_length rows;
  Relation_literal
    {
      kind =
        {
          row_kind = List.mapi (positional_attribute_with_kind ~rows) heading;
          refinements = key_refinements key;
        };
      rows;
    }

(* The attributes of a type with [attribute_types]. Fails, naming [context],
   on a repeated attribute. *)
let type_attributes ~context (attribute_types : Ast.attribute_type list) =
  check_for_repeated_attributes ~context (List.map fst attribute_types);
  List.map
    (fun (reference, kind) -> attribute_with_kind reference kind)
    attribute_types

let lower_row_type attribute_types : Plan.Logical.t =
  Row_type_literal (type_attributes ~context:"row type" attribute_types)

let lower_relation_type ~attribute_types ~key : Plan.Logical.t =
  Relation_type_literal
    {
      row_kind = type_attributes ~context:"relation type" attribute_types;
      refinements = key_refinements key;
    }

(* Names the language gives a value of its own, which a table can't take. *)
let built_in_names = [ "tables" ]

(* The name of the table [ast] refers to, for an operator such as [insert]
   that changes a table. Only a bare name is a table reference; anything else
   fails, naming [context] and what [ast] is instead. Whether the table
   exists is checked later, by typecheck. *)
let lower_table_reference ~context (ast : Ast.t) =
  match ast with
  | Name table_name -> table_name
  | As _ -> reject_as ~context
  | _ -> fail_expected ~context ~expected:"a table reference" ast

(* The expression [ast] means in an expression position, such as [restrict]'s
   predicate. A bare name is an attribute here, not a table, while the
   argument of [exists] or [only] is a relation. [context] names the function
   whose argument this is, for the error on any other call. *)
let rec lower_expression ~context (ast : Ast.t) : Plan.Logical.t Expression.t =
  match ast with
  | Name name -> Attribute { qualifier = None; name }
  | Qualified_name { qualifier; name } ->
      Attribute { qualifier = Some qualifier; name }
  | Literal value -> Literal value
  | Compare { left; operator; right } ->
      Compare
        {
          left = lower_expression ~context left;
          operator;
          right = lower_expression ~context right;
        }
  | And (left, right) ->
      And (lower_expression ~context left, lower_expression ~context right)
  | Or (left, right) ->
      Or (lower_expression ~context left, lower_expression ~context right)
  | Not operand -> Not (lower_expression ~context operand)
  | Default { value; default } ->
      Default
        {
          value = lower_expression ~context value;
          default = lower_expression ~context default;
        }
  | In { value; subquery } ->
      In
        {
          value = lower_expression ~context value;
          subquery = lower_relation ~context:"in" subquery;
        }
  | Call { name = "exists"; arguments } -> lower_exists arguments
  | Call { name = "only"; arguments } -> lower_only arguments
  | Call { name; _ } ->
      failwith
        (Printf.sprintf "%s: expected an expression, got a call to %s" context
           name)
  | As _ -> reject_as ~context
  | Row _ | Relation _ | Positional_relation _ | Row_type _ | Relation_type _ ->
      fail_expected ~context ~expected:"an expression" ast

(* A subquery, true when its relation has any rows. Whether the argument is
   read-only is checked later, by typecheck. *)
and lower_exists arguments : Plan.Logical.t Expression.t =
  let subquery = one_argument ~function_name:"exists" arguments in
  Exists (lower_relation ~context:"exists" subquery)

(* A subquery, the single value of its relation. Whether the relation has
   one attribute is checked later, by typecheck, and whether it has one row
   by evaluation. *)
and lower_only arguments : Plan.Logical.t Expression.t =
  let subquery = one_argument ~function_name:"only" arguments in
  Only (lower_relation ~context:"only" subquery)

(* The plan [ast] means in a relation position. [as] there gives every
   attribute of the relation a new qualifier. [context] names the function
   whose argument this is, or ["expression"] for a whole query, for the error on
   an expression. *)
and lower_relation ~context (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Name "tables" -> Tables
  | Name table_name -> Scan { table_name; written_as = "scan" }
  | Call { name = "cross"; arguments } -> lower_cross arguments
  | Call { name = ("restrict" | "where") as function_name; arguments } ->
      lower_restrict ~function_name arguments
  | Call { name = ("project" | "select") as function_name; arguments } ->
      lower_project ~function_name arguments
  | Call { name = "join"; arguments } -> lower_join arguments
  | Call { name = "type"; arguments } -> lower_type arguments
  | Call { name = "insert"; arguments } -> lower_insert arguments
  | Call { name = "create"; arguments } -> lower_create arguments
  | Call { name = "drop"; arguments } -> lower_drop arguments
  | Call { name = "exists" | "only"; _ } ->
      fail_expected ~context ~expected:"a relation" ast
  | Call { name; _ } -> failwith (Printf.sprintf "%s: unknown function" name)
  | Row attribute_values -> lower_row attribute_values
  | Relation rows -> lower_relation_literal rows
  | Positional_relation { heading; key; rows } ->
      lower_positional_relation heading ~key rows
  | Row_type attribute_types -> lower_row_type attribute_types
  | Relation_type { attribute_types; key } ->
      lower_relation_type ~attribute_types ~key
  | As { value; name } ->
      Requalify { input = lower_relation ~context value; qualifier = name }
  | Qualified_name _ | Literal _ | Compare _ | And _ | Or _ | Not _ | In _
  | Default _ ->
      fail_expected ~context ~expected:"a relation" ast

(* The plan [ast] means as a whole query, or as [type]'s argument: an
   expression, read outside any row, or otherwise a relation. A bare name is
   a table here, and [as] requalifies a relation, as in a relation position.
   [context] is as for [lower_relation]. *)
and lower_query ~context (ast : Ast.t) : Plan.Logical.t =
  match (ast, category ast) with
  | (Name _ | As _), _ | _, (`Type | `Relation | `Row) ->
      lower_relation ~context ast
  | _, `Expression -> Expression (lower_expression ~context ast)

and lower_cross arguments : Plan.Logical.t =
  let left, right = two_arguments ~function_name:"cross" arguments in
  Cross_product
    {
      left = lower_relation ~context:"cross" left;
      right = lower_relation ~context:"cross" right;
      written_as = "cross";
    }

(* [function_name] is how the user spelled [restrict], which also answers
   to [where], for errors and for the plan's [written_as]. *)
and lower_restrict ~function_name arguments : Plan.Logical.t =
  let input, predicate = two_arguments ~function_name arguments in
  Restrict
    {
      input = lower_relation ~context:function_name input;
      predicate = lower_expression ~context:function_name predicate;
      written_as = function_name;
    }

(* [function_name] is how the user spelled [project], which also answers to
   [select], for errors and for the plan's [written_as]. *)
and lower_project ~function_name arguments : Plan.Logical.t =
  match unlabelled_arguments ~function_name arguments with
  | [] | [ _ ] -> failwith (function_name ^ ": expected at least one attribute")
  | input :: attributes ->
      Project
        {
          input = lower_relation ~context:function_name input;
          attributes =
            List.map
              (fun attribute : Plan.Projection.entry ->
                Item (lower_projection_item ~function_name attribute))
              attributes;
          written_as = function_name;
        }

(* A join is a cross product restricted by the [on:] predicate, as the
   plan has no join of its own. Both are [written_as] [join], so their errors
   name what the user wrote. *)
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
            Cross_product
              {
                left = lower_relation ~context:"join" left;
                right = lower_relation ~context:"join" right;
                written_as = "join";
              };
          predicate = lower_expression ~context:"join" predicate;
          written_as = "join";
        }
  | _ -> failwith "join: expected join(left, right, on: predicate)"

and lower_type arguments : Plan.Logical.t =
  match one_argument ~function_name:"type" arguments with
  | Call { name = "type"; _ } | Row_type _ | Relation_type _ ->
      failwith "type: input is already a type"
  | input -> Type_op { input = lower_query ~context:"type" input }

and lower_insert (arguments : Ast.argument list) : Plan.Logical.t =
  match arguments with
  | [
   { label = None; value = source }; { label = Some "into"; value = target };
  ] ->
      Insert
        {
          table_name = lower_table_reference ~context:"insert" target;
          source = lower_relation ~context:"insert" source;
        }
  | _ -> failwith "insert: expected insert(source, into: table)"

(* A create from a relation or a relation type. Typecheck works out the new
   table's type from either, so lowering doesn't tell them apart. Fails on a
   built-in name, which a table would be unreachable under. *)
and lower_create arguments : Plan.Logical.t =
  let source, target = two_arguments ~function_name:"create" arguments in
  let table_name = lower_table_reference ~context:"create" target in
  if List.mem table_name built_in_names then
    failwith (Printf.sprintf "create: %S is a built-in name" table_name);
  Create_table { table_name; source = lower_relation ~context:"create" source }

and lower_drop arguments : Plan.Logical.t =
  let target = one_argument ~function_name:"drop" arguments in
  Drop_table { table_name = lower_table_reference ~context:"drop" target }

let lower ast = lower_query ~context:"expression" ast
