type t = {
  kind : Relation.kind;
  generated_attribute : string option;
  indexed_attributes : string list;
}

let indexes { kind; indexed_attributes; _ } : Index.t list =
  { attribute_names = Relation.key_names kind; is_for_key = true }
  :: List.map
       (fun attribute_name : Index.t ->
         { attribute_names = [ attribute_name ]; is_for_key = false })
       indexed_attributes
