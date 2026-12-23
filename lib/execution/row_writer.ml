open Dovetail_core
module Storage = Dovetail_storage

let read_every_row (source_relation : _ Relation.t) =
  {
    source_relation with
    value = List.to_seq (List.of_seq source_relation.value);
  }

(* Where an attribute of a row being written gets its value. *)
type value_source =
  | Source_position of int (* From this position in the source row. *)
  | Generated (* The target table generates it. *)

(* Where each target attribute gets its value, in target order: from the
   attribute of [source_row_kind] with the same bare name or, when there is
   none, from the table. *)
let find_value_sources ~source_row_kind (target : Table_declaration.t) =
  List.map
    (fun (target_attribute : Row.attribute) ->
      match
        Row.find_attribute source_row_kind
          { qualifier = None; name = target_attribute.name }
      with
      | Ok (position, _source_attribute) -> Source_position position
      | Error _ when target.generated_attribute = Some target_attribute.name ->
          Generated
      (* Typecheck has rejected a source that repeats a bare name, or is
         missing an attribute the table doesn't generate. *)
      | Error _ -> assert false)
    target.kind.row_kind

(* The row to write for [source_row], with a value from each of
   [value_sources]. Each call generates new values. *)
let build_target_row ~value_sources source_row =
  Array.of_list
    (List.map
       (function
         | Source_position position -> source_row.(position)
         | Generated -> Scalar.Uuid (Uuid_generator.generate ()))
       value_sources)

(* Finds the key attribute of a stored table of [kind], and its position. *)
let key_attribute (kind : Relation.kind) =
  match Relation.key_attributes kind with
  | [ key_attribute ] -> key_attribute
  (* TODO(composite-key): word the errors for a key of several attributes.
     [Row_codec] refuses to create a table without a single-attribute key. *)
  | _ -> assert false

(* Build the target row for one source row, insert it, and return it as
   written. Fails if storage refuses the row's key. *)
let write_one_row ~error_prefix ~target_table ~write_transaction ~value_sources
    source_row =
  let target_row = build_target_row ~value_sources source_row in
  let position, attribute = key_attribute (Storage.Table.kind target_table) in
  match Storage.Table.insert target_table write_transaction target_row with
  | Ok () -> target_row
  | Error `Duplicate_key ->
      failwith
        (Printf.sprintf "%s: row with key %s already exists" error_prefix
           (Scalar.to_string target_row.(position)))
  | Error `Key_too_long ->
      failwith
        (Printf.sprintf
           "%s: key %S is too long; a string key can be at most %d bytes"
           error_prefix attribute.name Storage.Table.max_string_key_length)

(* Write [source_relation]'s rows into [target_table]. Works out
   once where each attribute's value comes from, then puts each source row
   through [write_one_row]. Returns the rows written, in source order.
   [error_prefix] is the already-formatted operator-named prefix
   (e.g. [insert: into "orders"]) the caller supplies; it appears in every
   user-facing error this helper or its callees raise. *)
let write_source_rows_into_table ~error_prefix ~target_table ~write_transaction
    ~(source_relation : _ Relation.t) =
  let value_sources =
    find_value_sources ~source_row_kind:source_relation.kind.row_kind
      (Storage.Table.declaration target_table)
  in
  (* [List.of_seq] runs every write before this returns, in source order. *)
  List.of_seq
    (Seq.map
       (write_one_row ~error_prefix ~target_table ~write_transaction
          ~value_sources)
       source_relation.value)
