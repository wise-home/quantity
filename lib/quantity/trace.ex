defmodule Quantity.Trace do
  @moduledoc """
  Records how a Quantity was calculated, as a tree of operations with optional metadata.

  Tracing is opt-in. A quantity becomes traced when it is annotated with `Quantity.annotate/2` or when an operation is
  given a `meta:` option. Any operation with a traced operand returns a traced result; untraced quantities and scalars
  used along the way are recorded as `:input` leaves without metadata.

  Each node holds the result (`value` and `unit`) at that step, so intermediate values are available without
  recomputing. `meta` on an `:input` node describes the input; on any other node it describes the operation.

  iex> ~Q[10.000 kWh]
  ...> |> Quantity.annotate(%{device_id: 7})
  ...> |> Quantity.mult(~d[0.5], meta: %{name: "reduction factor"})
  ...> |> Quantity.round(2)
  ...> |> Quantity.Trace.explain()
  ~S'''
  5.00 kWh = round(5.0000 kWh, 2)
  └─ 5.0000 kWh = 10.000 kWh * 0.5  reduction factor
     └─ 10.000 kWh                  device_id: 7
  '''
  |> String.trim_trailing()
  """

  @type op :: :input | :add | :sub | :sum | :mult | :div | :inverse | :round | :abs | :convert_unit

  @type t :: %__MODULE__{
          op: op,
          operands: [t],
          args: keyword,
          meta: map,
          value: Decimal.t(),
          unit: Quantity.unit()
        }

  @type meta :: map | keyword

  @export_version 1

  defstruct op: :input,
            operands: [],
            args: [],
            meta: %{},
            value: nil,
            unit: nil

  @doc false
  @spec annotate(Quantity.t(), meta) :: Quantity.t()
  def annotate(%Quantity{trace: nil} = quantity, meta) do
    %{quantity | trace: %{to_node(quantity) | meta: Map.new(meta)}}
  end

  def annotate(%Quantity{trace: trace} = quantity, meta) do
    %{quantity | trace: %{trace | meta: Map.merge(trace.meta, Map.new(meta))}}
  end

  @doc false
  @spec record(Quantity.t(), op, [Quantity.t()], keyword, keyword) :: Quantity.t()
  def record(%Quantity{} = result, op, operands, opts, args \\ []) do
    meta = Keyword.get(opts, :meta)

    if meta != nil or Enum.any?(operands, &traced?/1) do
      trace = %__MODULE__{
        op: op,
        operands: Enum.map(operands, &to_node/1),
        args: args,
        meta: Map.new(meta || %{}),
        value: result.value,
        unit: result.unit
      }

      %{result | trace: trace}
    else
      result
    end
  end

  @doc """
  Exports the trace of a quantity as nested, JSON-encodable maps for storage.

  Operation names and values become strings. `meta` is passed through as is, so whether it can be encoded is up to the
  caller. An untraced quantity exports as a single `"input"` leaf.

  iex> ~Q[2 kWh] |> Quantity.annotate(%{device_id: 7}) |> Quantity.Trace.to_map()
  %{
    "version" => 1,
    "trace" => %{"op" => "input", "value" => "2 kWh", "args" => %{}, "meta" => %{device_id: 7}, "operands" => []}
  }
  """
  @spec to_map(Quantity.t() | t) :: map
  def to_map(%Quantity{} = quantity), do: quantity |> to_node() |> to_map()
  def to_map(%__MODULE__{} = trace), do: %{"version" => @export_version, "trace" => node_to_map(trace)}

  defp node_to_map(trace) do
    %{
      "op" => Atom.to_string(trace.op),
      "value" => value_string(trace),
      "args" => Map.new(trace.args, fn {key, value} -> {Atom.to_string(key), value} end),
      "meta" => trace.meta,
      "operands" => Enum.map(trace.operands, &node_to_map/1)
    }
  end

  @doc """
  Renders the trace as a human-readable tree, one formula per line with the result first.

  Metadata is shown in a right-aligned label column: `:name` first without its key, then the remaining keys
  alphabetically. Operands without operands and metadata, such as scalars, only appear inline in their formula.
  """
  @spec explain(Quantity.t() | t) :: String.t()
  def explain(%Quantity{} = quantity), do: quantity |> to_node() |> explain()

  def explain(%__MODULE__{} = trace) do
    rows = explain_rows(trace, "", "")
    width = rows |> Enum.map(fn {left, _label} -> String.length(left) end) |> Enum.max()

    Enum.map_join(rows, "\n", fn
      {left, ""} -> left
      {left, label} -> String.pad_trailing(left, width) <> "  " <> label
    end)
  end

  @max_inline_sum_operands 4

  defp explain_rows(trace, prefix, child_prefix) do
    row = {prefix <> describe(trace), label(trace.meta)}
    children = Enum.filter(trace.operands, &expandable?/1)
    last_index = length(children) - 1

    child_rows =
      children
      |> Enum.with_index()
      |> Enum.flat_map(fn
        {child, ^last_index} -> explain_rows(child, child_prefix <> "└─ ", child_prefix <> "   ")
        {child, _index} -> explain_rows(child, child_prefix <> "├─ ", child_prefix <> "│  ")
      end)

    [row | child_rows]
  end

  defp expandable?(%__MODULE__{operands: [], meta: meta}), do: map_size(meta) > 0
  defp expandable?(%__MODULE__{}), do: true

  defp describe(%{op: :input} = trace), do: value_string(trace)
  defp describe(trace), do: value_string(trace) <> " = " <> formula(trace)

  defp formula(%{op: :add, operands: [a, b]}), do: "#{value_string(a)} + #{value_string(b)}"
  defp formula(%{op: :sub, operands: [a, b]}), do: "#{value_string(a)} - #{value_string(b)}"
  defp formula(%{op: :mult, operands: [a, b]}), do: "#{value_string(a)} * #{value_string(b)}"
  defp formula(%{op: :div, operands: [a, b]}), do: "#{value_string(a)} / #{value_string(b)}"
  defp formula(%{op: :inverse, operands: [a]}), do: "1 / #{value_string(a)}"
  defp formula(%{op: :abs, operands: [a]}), do: "|#{value_string(a)}|"
  defp formula(%{op: :round, operands: [a], args: args}), do: "round(#{value_string(a)}, #{args[:decimals]})"

  defp formula(%{op: :convert_unit, operands: [a], args: args}) do
    exponent = args[:exponent]
    old_unit = a.unit
    new_unit = args[:unit]

    cond do
      exponent > 0 -> "#{value_string(a)} / 10^#{exponent} #{ratio_unit(old_unit, new_unit)}"
      exponent < 0 -> "#{value_string(a)} * 10^#{-exponent} #{ratio_unit(new_unit, old_unit)}"
      true -> "#{value_string(a)} * 1 #{ratio_unit(new_unit, old_unit)}"
    end
  end

  defp formula(%{op: :sum, operands: operands}) when operands != [] and length(operands) <= @max_inline_sum_operands do
    Enum.map_join(operands, " + ", &value_string/1)
  end

  defp formula(%{op: :sum, operands: operands}), do: "sum of #{length(operands)}"

  defp ratio_unit(numerator, denominator) do
    1
    |> Decimal.new()
    |> Quantity.new({:div, numerator, denominator})
    |> Quantity.to_string()
    |> String.replace_prefix("1 ", "")
  end

  defp label(meta) do
    {name, rest} = Map.pop(meta, :name)

    rest_parts =
      rest
      |> Enum.sort_by(fn {key, _value} -> format_meta_value(key) end)
      |> Enum.map(fn {key, value} -> "#{format_meta_value(key)}: #{format_meta_value(value)}" end)

    name_parts = if Map.has_key?(meta, :name), do: [format_meta_value(name)], else: []

    Enum.join(name_parts ++ rest_parts, " · ")
  end

  # Lists are inspected because String.Chars would treat them as charlists
  defp format_meta_value(value) when is_binary(value), do: value
  defp format_meta_value(value) when is_nil(value) or is_list(value), do: inspect(value)

  defp format_meta_value(value) do
    if String.Chars.impl_for(value), do: Kernel.to_string(value), else: inspect(value)
  end

  defp value_string(trace), do: Quantity.to_string(%Quantity{value: trace.value, unit: trace.unit})

  defp traced?(%Quantity{trace: %__MODULE__{}}), do: true
  defp traced?(_), do: false

  defp to_node(%Quantity{trace: nil} = quantity), do: %__MODULE__{value: quantity.value, unit: quantity.unit}
  defp to_node(%Quantity{trace: trace}), do: trace
end
