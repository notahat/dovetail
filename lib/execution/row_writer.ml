module Storage = Dovetail_storage
open Dovetail_core

let read_every_row (source_relation : _ Relation.t) =
  {
    source_relation with
    value = List.to_seq (List.of_seq source_relation.value);
  }

(* For each target attribute, find the position in [source_row_kind] of the attribute
   with the same bare name, which supplies its value. [Plan.Typecheck]
   rejects an insert whose source is missing a target attribute or repeats a
   bare name, so the missing arm is an upstream-invariant violation by the
   time this helper runs. *)
let build_source_to_target_position_map ~source_row_kind
    ~(target_kind : Relation.kind) =
  List.map
    (fun (target_attribute : Row.attribute) ->
      match
        Row.find_attribute source_row_kind
          { qualifier = None; name = target_attribute.name }
      with
      | Ok (position, _source_attribute) -> position
      (* Typecheck has rejected an Insert whose source is missing a target
         attribute before Eval runs. *)
      | Error _ -> assert false)
    target_kind.row_kind

(* Reorder [source_row] into a row matching [target_kind]'s attribute order, by
   indexing through [position_map]. The map has one entry per target attribute, in
   target order, giving the source position for that attribute's value. *)
let project_to_target_order ~position_map source_row =
  Array.of_list
    (List.map
       (fun source_position -> source_row.(source_position))
       position_map)

(* Extract a human-readable string for the primary-key value of a row already
   projected to [target_kind]'s attribute order. Used only to build the
   PK-collision error message. *)
let primary_key_value_text (target_kind : Relation.kind) target_row =
  match Relation.primary_key_fields target_kind with
  | [ (position, _attribute) ] -> Scalar.to_string target_row.(position)
  (* TODO(composite-pk): render multi-attribute PKs once they are supported.
     [Row_codec] refuses to create a table without a single-attribute key. *)
  | _ -> assert false

(* Put one source row into target order and insert it, failing on a
   primary-key collision. *)
let write_one_row ~error_prefix ~target_table ~write_transaction ~position_map
    source_row =
  let target_row = project_to_target_order ~position_map source_row in
  match Storage.Table.insert target_table write_transaction target_row with
  | Ok () -> ()
  | Error `Duplicate_key ->
      failwith
        (Printf.sprintf "%s: row with primary key %s already exists"
           error_prefix
           (primary_key_value_text (Storage.Table.kind target_table) target_row))

(* Stream [source_relation]'s rows into [target_table]. Builds the
   source-to-target position map once, matching attributes by bare name, then
   iterates source rows through [write_one_row]. Returns the number of rows
   written. [error_prefix] is the already-formatted operator-named prefix
   (e.g. [insert: into "orders"]) the caller supplies; it appears in every
   user-facing error this helper or its callees raise. *)
let write_source_rows_into_table ~error_prefix ~target_table ~write_transaction
    ~(source_relation : _ Relation.t) =
  let position_map =
    build_source_to_target_position_map
      ~source_row_kind:source_relation.kind.row_kind
      ~target_kind:(Storage.Table.kind target_table)
  in
  (* The row-write is the point of the iteration and the count is
     incidental; [Seq.iter] + [ref] expresses that more honestly than
     folding the count through a [Seq.fold_left] accumulator. *)
  let written_rows = ref 0 in
  Seq.iter
    (fun source_row ->
      write_one_row ~error_prefix ~target_table ~write_transaction ~position_map
        source_row;
      incr written_rows)
    source_relation.value;
  !written_rows
