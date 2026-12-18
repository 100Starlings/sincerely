# frozen_string_literal: true

module Sincerely
  # Fits a string into the limit of its string column: on MySQL a VARCHAR(255) column rejects a
  # longer value. Anything else (a hash serialized into a text column, a timestamp, nil) is
  # returned as is.
  module ColumnLimit
    module_function

    def fit(model, attribute, value)
      column = model.columns_hash[attribute.to_s]
      return value unless value.is_a?(String) && column&.type == :string && column.limit

      value.truncate(column.limit)
    end
  end
end
