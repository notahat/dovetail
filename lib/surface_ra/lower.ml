open Dovetail_core
module Plan = Dovetail_plan

(* The values of [arguments], which must all be positional. Fails, naming
   [written_as], on a named argument. *)
let unlabelled_arguments ~written_as (arguments : Ast.argument list) =
  List.map
    (fun (argument : Ast.argument) ->
      Option.iter
        (fun label ->
          failwith
            (Printf.sprintf "%s: unexpected named argument %S" written_as label))
        argument.label;
      argument.value)
    arguments

(* Fails because [written_as] was given [values] rather than [count]
   arguments. *)
let fail_argument_count ~written_as ~count values =
  failwith
    (Printf.sprintf "%s: expected %d argument%s, got %d" written_as count
       (if count = 1 then "" else "s")
       (List.length values))

(* The value of [arguments], which must be one positional argument. Fails,
   naming [written_as], on a named argument or a wrong count. *)
let one_argument ~written_as arguments =
  match unlabelled_arguments ~written_as arguments with
  | [ value ] -> value
  | values -> fail_argument_count ~written_as ~count:1 values

(* The values of [arguments], which must be two positional arguments, in the
   order written. Fails, naming [written_as], on a named argument or a
   wrong count. *)
let two_arguments ~written_as arguments =
  match unlabelled_arguments ~written_as arguments with
  | [ first; second ] -> (first, second)
  | values -> fail_argument_count ~written_as ~count:2 values

(* Fails on [as] where it can't be used, naming [written_as], the function whose
   argument it is. *)
let reject_as ~written_as =
  failwith
    (Printf.sprintf
       "%s: `as` is only allowed in project's list or on a relation" written_as)

(* The rung of what [ast] gives. A call is what its function gives: [exists]
   and [only] give a scalar, [type] a type, and any other function a relation.
   [value as name] is whatever [value] is. A bare name is a scalar here,
   though a relation position reads it as a table. *)
let rec rung (ast : Ast.t) : Plan.Plan_kind.rung =
  match ast with
  | Name _ | Qualified_name _ | Literal _ | Compare _ | And _ | Or _ | Not _
  | In _ | Default _
  | Call { name = "exists" | "only"; _ } ->
      Scalar
  | Call { name = "type"; _ } | Row_type _ | Relation_type _ -> Kind
  | Call _ | Relation _ | Positional_relation _ -> Relation
  | Row _ -> Row
  | As { value; _ } -> rung value

(* What [ast] is, with its article, as in "a row", for an error naming what
   was found where something else was expected. *)
let describe ast =
  match rung ast with
  | Scalar -> "a scalar"
  | Kind -> "a type"
  | Relation -> "a relation"
  | Row -> "a row"

(* Fails because [ast] isn't [expected], as in "a relation", naming
   [written_as], the function whose argument [ast] is. *)
let fail_expected ~written_as ~expected ast =
  failwith
    (Printf.sprintf "%s: expected %s, got %s" written_as expected (describe ast))

(* The attribute [ast] names, in [project]'s list. [written_as] is how
   the user spelled [project], for the error. *)
let lower_attribute ~written_as (ast : Ast.t) : Row.attribute_reference =
  match ast with
  | Name name -> { qualifier = None; name }
  | Qualified_name { qualifier; name } -> { qualifier = Some qualifier; name }
  | _ -> failwith (written_as ^ ": expected an attribute name")

(* One item of [project]'s list: an attribute, optionally renamed with [as].
   [written_as] is as for [lower_attribute]. *)
let lower_projection_item ~written_as (ast : Ast.t) : Plan.Projection.item =
  match ast with
  | As { value; name } ->
      { reference = lower_attribute ~written_as value; new_name = Some name }
  | _ -> { reference = lower_attribute ~written_as ast; new_name = None }

(* Fails on an attribute that appears twice in [references], qualifier and
   name alike. The message starts with [written_as], naming what holds the
   attributes. *)
let check_for_repeated_attributes ~written_as
    (references : Row.attribute_reference list) =
  match Plan.Repeats.find references with
  | [] -> ()
  | reference :: _ ->
      failwith
        (Printf.sprintf "%s: attribute %S appears twice" written_as
           (Row.attribute_reference_to_string reference))

(* Fails, naming [written_as], on an attribute that appears twice in a row's
   [attribute_values]. *)
let check_row_for_repeated_attributes ~written_as
    (attribute_values : Ast.attribute_value list) =
  check_for_repeated_attributes ~written_as (List.map fst attribute_values)

let lower_row attribute_values : Plan.Logical.t =
  check_row_for_repeated_attributes ~written_as:"row literal" attribute_values;
  Row_literal { attribute_values }

(* [attribute_values]' attributes in braces, as in [{id, users.name}]. *)
let describe_attributes (attribute_values : Ast.attribute_value list) =
  let names =
    List.map
      (fun (reference, _) -> Row.attribute_reference_to_string reference)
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

(* Fails if [key] names an attribute that isn't in [row_kind], or names one
   twice. The error starts with [written_as], such as "relation type". *)
let check_key ~written_as ~(row_kind : Row.kind)
    (key : Row.attribute_reference list) =
  let references = List.map Row.reference_of_attribute row_kind in
  List.iter
    (fun reference ->
      if not (List.mem reference references) then
        failwith
          (Printf.sprintf "%s: unknown key attribute %S" written_as
             (Row.attribute_reference_to_string reference)))
    key;
  match Plan.Repeats.find key with
  | [] -> ()
  | reference :: _ ->
      failwith
        (Printf.sprintf "%s: key attribute %S appears twice" written_as
           (Row.attribute_reference_to_string reference))

(* Builds a relation's kind from its attributes and its key. [key] is empty if
   the user didn't write one. Fails if [check_key] rejects the key. *)
let relation_kind ~written_as ~row_kind key : Relation.kind =
  check_key ~written_as ~row_kind key;
  let refinements : Relation.refinement list =
    match key with [] -> [] | _ -> [ Key key ]
  in
  { row_kind; refinements }

(* The relation literal with [rows] and [key]. Its attributes are the first
   row's, in that row's order, each with the type its values give, as
   {!attribute_kind_of_values} says. Every other row must have the same
   attributes, in any order, and its values are put in the first row's
   order. Fails on rows with different attributes, a repeated attribute within a
   row, an attribute whose every value is [none], or a key that
   [check_key] rejects. *)
let lower_relation_literal ~key (rows : Ast.attribute_value list list) :
    Plan.Logical.t =
  List.iter
    (check_row_for_repeated_attributes ~written_as:"relation literal")
    rows;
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
                 (Row.attribute_reference_to_string reference))
      in
      let row_kind = List.mapi attribute_of_entry first_row in
      Relation_literal
        {
          kind = relation_kind ~written_as:"relation literal" ~row_kind key;
          rows = ordered_rows;
        }

(* The attribute of a positional relation literal's type for
   [heading_attribute], the heading's [index]th. Its type is the declared
   one, or else the type its values in [rows] give, as
   {!attribute_kind_of_values} says. Fails when neither gives one: an empty
   relation with an untyped attribute, or one whose every value is [none]. *)
let positional_attribute_with_kind ~rows index
    (heading_attribute : Ast.heading_attribute) =
  let attribute_name =
    Row.attribute_reference_to_string heading_attribute.reference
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
   length differs from the heading's, an untyped attribute whose values give no
   type, or a key that [check_key] rejects. Whether the values agree
   with the types is checked later, by typecheck. *)
let lower_positional_relation (heading : Ast.heading_attribute list) ~key rows :
    Plan.Logical.t =
  let references =
    List.map
      (fun (heading_attribute : Ast.heading_attribute) ->
        heading_attribute.reference)
      heading
  in
  check_for_repeated_attributes ~written_as:"relation literal" references;
  let attribute_count = List.length references in
  let check_length row =
    let value_count = List.length row in
    if value_count <> attribute_count then
      failwith
        (Printf.sprintf "relation literal: expected %d values per row, got %d"
           attribute_count value_count)
  in
  List.iter check_length rows;
  let row_kind = List.mapi (positional_attribute_with_kind ~rows) heading in
  Relation_literal
    { kind = relation_kind ~written_as:"relation literal" ~row_kind key; rows }

(* The attributes of a type with [attribute_types]. Fails, naming [written_as],
   on a repeated attribute. *)
let type_attributes ~written_as (attribute_types : Ast.attribute_type list) =
  check_for_repeated_attributes ~written_as (List.map fst attribute_types);
  List.map
    (fun (reference, kind) -> attribute_with_kind reference kind)
    attribute_types

let lower_row_type attribute_types : Plan.Logical.t =
  Row_type_literal (type_attributes ~written_as:"row type" attribute_types)

let lower_relation_type ~attribute_types ~key : Plan.Logical.t =
  let written_as = "relation type" in
  let row_kind = type_attributes ~written_as attribute_types in
  Relation_type_literal (relation_kind ~written_as ~row_kind key)

(* Names the language gives a value of its own, which a table can't take. *)
let built_in_names = [ "tables" ]

(* The name of the table [ast] refers to, for an operator such as [insert]
   that changes a table. Only a bare name is a table name. Anything else fails,
   naming [written_as] and what [ast] is instead. Whether the table exists is
   checked later, by typecheck. *)
let lower_table_name ~written_as (ast : Ast.t) =
  match ast with
  | Name table_name -> table_name
  | As _ -> reject_as ~written_as
  | _ -> fail_expected ~written_as ~expected:"a table name" ast

(* The name of the attribute [ast] refers to, for an operator such as [create]
   that takes one of a single table's attributes, after [label]. There's no other
   table to tell apart, so only a bare name will do. *)
let lower_attribute_name ~written_as ~label (ast : Ast.t) =
  match ast with
  | Name attribute_name -> attribute_name
  | _ ->
      failwith
        (Printf.sprintf
           "%s: expected an attribute name without a table after `%s:`"
           written_as label)

(* The attribute that [create]'s [generate:] arguments name, or [None] if there
   are none. *)
let lower_generated_attribute (arguments : Ast.argument list) =
  match arguments with
  | [] -> None
  | [ { value; _ } ] ->
      Some (lower_attribute_name ~written_as:"create" ~label:"generate" value)
  | _ -> failwith "create: only one attribute can be generated"

(* The expression [ast] means in an expression position, such as [restrict]'s
   predicate. A bare name is an attribute here, not a table, while the
   argument of [exists] or [only] is a relation. [written_as] names the function
   whose argument this is, for the error on any other call. *)
let rec lower_expression ~written_as (ast : Ast.t) : Plan.Logical.t Expression.t
    =
  match ast with
  | Name name -> Attribute_reference { qualifier = None; name }
  | Qualified_name { qualifier; name } ->
      Attribute_reference { qualifier = Some qualifier; name }
  | Literal value -> Literal value
  | Compare { left; operator; right } ->
      Compare
        {
          left = lower_expression ~written_as left;
          operator;
          right = lower_expression ~written_as right;
        }
  | And (left, right) ->
      And (lower_expression ~written_as left, lower_expression ~written_as right)
  | Or (left, right) ->
      Or (lower_expression ~written_as left, lower_expression ~written_as right)
  | Not operand -> Not (lower_expression ~written_as operand)
  | Default { value; default } ->
      Default
        {
          value = lower_expression ~written_as value;
          default = lower_expression ~written_as default;
        }
  | In { value; subquery } ->
      In
        {
          value = lower_expression ~written_as value;
          subquery = lower_relation ~written_as:"in" subquery;
        }
  | Call { name = "exists"; arguments } -> lower_exists arguments
  | Call { name = "only"; arguments } -> lower_only arguments
  | Call { name; _ } ->
      failwith
        (Printf.sprintf "%s: expected a scalar, got a call to `%s`" written_as
           name)
  | As _ -> reject_as ~written_as
  | Row _ | Relation _ | Positional_relation _ | Row_type _ | Relation_type _ ->
      fail_expected ~written_as ~expected:"a scalar" ast

(* A subquery, true when its relation has any rows. Whether the argument is
   read-only is checked later, by typecheck. *)
and lower_exists arguments : Plan.Logical.t Expression.t =
  let subquery = one_argument ~written_as:"exists" arguments in
  Exists (lower_relation ~written_as:"exists" subquery)

(* A subquery, the single value of its relation. Whether the relation has
   one attribute is checked later, by typecheck, and whether it has one row
   by evaluation. *)
and lower_only arguments : Plan.Logical.t Expression.t =
  let subquery = one_argument ~written_as:"only" arguments in
  Only (lower_relation ~written_as:"only" subquery)

(* The plan [ast] means in a relation position. [as] there gives every
   attribute of the relation a new qualifier. [written_as] names the function
   whose argument this is, or ["expression"] for a whole query, for the error on
   an expression. *)
and lower_relation ~written_as (ast : Ast.t) : Plan.Logical.t =
  match ast with
  | Name "tables" -> Tables
  | Name table_name -> Scan { table_name; written_as = "scan" }
  | Call { name = "cross"; arguments } -> lower_cross arguments
  | Call { name = ("restrict" | "where") as written_as; arguments } ->
      lower_restrict ~written_as arguments
  | Call { name = ("project" | "select") as written_as; arguments } ->
      lower_project ~written_as arguments
  | Call { name = "join"; arguments } -> lower_join arguments
  | Call { name = "type"; arguments } -> lower_type arguments
  | Call { name = "insert"; arguments } -> lower_insert arguments
  | Call { name = "create"; arguments } -> lower_create arguments
  | Call { name = "index"; arguments } -> lower_index arguments
  | Call { name = "drop"; arguments } -> lower_drop arguments
  | Call { name = "exists" | "only"; _ } ->
      fail_expected ~written_as ~expected:"a relation" ast
  | Call { name; _ } -> failwith (Printf.sprintf "%s: unknown function" name)
  | Row attribute_values -> lower_row attribute_values
  | Relation { rows; key } -> lower_relation_literal ~key rows
  | Positional_relation { heading; key; rows } ->
      lower_positional_relation heading ~key rows
  | Row_type attribute_types -> lower_row_type attribute_types
  | Relation_type { attribute_types; key } ->
      lower_relation_type ~attribute_types ~key
  | As { value; name } ->
      Requalify { input = lower_relation ~written_as value; qualifier = name }
  | Qualified_name _ | Literal _ | Compare _ | And _ | Or _ | Not _ | In _
  | Default _ ->
      fail_expected ~written_as ~expected:"a relation" ast

(* The plan [ast] means as a whole query, or as [type]'s argument: an
   expression, read outside any row, or otherwise a relation. A bare name is
   a table here, and [as] requalifies a relation, as in a relation position.
   [written_as] is as for [lower_relation]. *)
and lower_query ~written_as (ast : Ast.t) : Plan.Logical.t =
  match (ast, rung ast) with
  | (Name _ | As _), _ | _, (Kind | Relation | Row) ->
      lower_relation ~written_as ast
  | _, Scalar -> Expression (lower_expression ~written_as ast)

and lower_cross arguments : Plan.Logical.t =
  let left, right = two_arguments ~written_as:"cross" arguments in
  Cross_product
    {
      left = lower_relation ~written_as:"cross" left;
      right = lower_relation ~written_as:"cross" right;
      written_as = "cross";
    }

(* [written_as] is how the user spelled [restrict], which also answers
   to [where], for errors and for the plan's [written_as]. *)
and lower_restrict ~written_as arguments : Plan.Logical.t =
  let input, predicate = two_arguments ~written_as arguments in
  Restrict
    {
      input = lower_relation ~written_as input;
      predicate = lower_expression ~written_as predicate;
      written_as;
    }

(* [written_as] is how the user spelled [project], which also answers to
   [select], for errors and for the plan's [written_as]. *)
and lower_project ~written_as arguments : Plan.Logical.t =
  match unlabelled_arguments ~written_as arguments with
  | [] | [ _ ] -> failwith (written_as ^ ": expected at least one attribute")
  | input :: attributes ->
      Project
        {
          input = lower_relation ~written_as input;
          entries =
            List.map
              (fun attribute : Plan.Projection.entry ->
                Item (lower_projection_item ~written_as attribute))
              attributes;
          written_as;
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
                left = lower_relation ~written_as:"join" left;
                right = lower_relation ~written_as:"join" right;
                written_as = "join";
              };
          predicate = lower_expression ~written_as:"join" predicate;
          written_as = "join";
        }
  | _ -> failwith "join: expected `join(left, right, on: predicate)`"

and lower_type arguments : Plan.Logical.t =
  match one_argument ~written_as:"type" arguments with
  | Call { name = "type"; _ } | Row_type _ | Relation_type _ ->
      failwith "type: input is already a type"
  | input -> Type_of { input = lower_query ~written_as:"type" input }

and lower_insert (arguments : Ast.argument list) : Plan.Logical.t =
  match arguments with
  | [
   { label = None; value = source }; { label = Some "into"; value = target };
  ] ->
      Insert
        {
          table_name = lower_table_name ~written_as:"insert" target;
          source = lower_relation ~written_as:"insert" source;
        }
  | _ -> failwith "insert: expected `insert(source, into: table)`"

(* A create from a relation or a relation type. Typecheck works out the new
   table's type from either, so lowering doesn't tell them apart. Fails on a
   built-in name, which a table would be unreachable under. *)
and lower_create (arguments : Ast.argument list) : Plan.Logical.t =
  let generate_arguments, other_arguments =
    List.partition
      (fun (argument : Ast.argument) -> argument.label = Some "generate")
      arguments
  in
  let source, target = two_arguments ~written_as:"create" other_arguments in
  let table_name = lower_table_name ~written_as:"create" target in
  if List.mem table_name built_in_names then
    failwith (Printf.sprintf "create: %S is a built-in name" table_name);
  Create_table
    {
      table_name;
      source = lower_relation ~written_as:"create" source;
      generated_attribute = lower_generated_attribute generate_arguments;
    }

and lower_index (arguments : Ast.argument list) : Plan.Logical.t =
  match arguments with
  | [ { label = None; value = target }; { label = Some "on"; value } ] ->
      Create_index
        {
          table_name = lower_table_name ~written_as:"index" target;
          attribute_name =
            lower_attribute_name ~written_as:"index" ~label:"on" value;
        }
  | _ -> failwith "index: expected `index(table, on: attribute)`"

and lower_drop arguments : Plan.Logical.t =
  let target = one_argument ~written_as:"drop" arguments in
  Drop_table { table_name = lower_table_name ~written_as:"drop" target }

let lower ast = lower_query ~written_as:"expression" ast
