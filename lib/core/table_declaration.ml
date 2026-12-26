type t = {
  kind : Relation.kind;
  generated_attribute : string option;
  indexed_attributes : string list;
}

let key_index { kind; _ } : Index.t =
  { attribute_names = Relation.key_names kind; is_for_key = true }

let indexes declaration =
  key_index declaration
  :: List.map
       (fun attribute_name : Index.t ->
         { attribute_names = [ attribute_name ]; is_for_key = false })
       declaration.indexed_attributes
