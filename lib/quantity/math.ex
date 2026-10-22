defmodule Quantity.Math do
  @moduledoc """
  Functions for doing math with Quantities.

  All functions accept `opts` with a `:meta` key that records the operation with metadata, see `Quantity.Trace`.
  """

  import Kernel, except: [div: 2]

  alias Quantity.Trace

  @doc """
  Add two Quantities, keeping the unit

  iex> add(~Q[1.34 MWh], ~Q[3.49 MWh])
  {:ok, ~Q[4.83 MWh]}

  iex> add(~Q[1.234567 days], ~Q[3.5 days])
  {:ok, ~Q[4.734567 days]}

  iex> add(~Q[10 goats], ~Q[40 sheep])
  :error
  """
  @spec add(Quantity.t(), Quantity.t(), Quantity.opts()) :: {:ok, Quantity.t()} | :error
  def add(a, b, opts \\ [])

  def add(%{unit: unit} = a, %{unit: unit} = b, opts) do
    {:ok, a.value |> Decimal.add(b.value) |> Quantity.new(unit) |> Trace.record(:add, [a, b], opts)}
  end

  def add(_, _, _) do
    :error
  end

  @doc """
  Add two Quantities, but raise an ArgumentError on error

  iex> add!(~Q[50.94 kWh], ~Q[49.40 kWh])
  ~Q[100.34 kWh]
  """
  @spec add!(Quantity.t(), Quantity.t(), Quantity.opts()) :: Quantity.t()
  def add!(a, b, opts \\ []) do
    case add(a, b, opts) do
      {:ok, result} ->
        result

      :error ->
        raise(ArgumentError,
          message: "#{inspect(a)}, #{inspect(b)}"
        )
    end
  end

  @doc """
  Subtract two Quantities, keeping the unit

  iex> sub(~Q[99 bottles of beer], ~Q[2 bottles of beer])
  {:ok, ~Q[97 bottles of beer]}

  iex> sub(~Q[2 bananas], ~Q[1 apple])
  :error
  """
  @spec sub(Quantity.t(), Quantity.t(), Quantity.opts()) :: {:ok, Quantity.t()} | :error
  def sub(a, b, opts \\ [])

  def sub(%{unit: unit} = a, %{unit: unit} = b, opts) do
    {:ok, a.value |> Decimal.sub(b.value) |> Quantity.new(unit) |> Trace.record(:sub, [a, b], opts)}
  end

  def sub(_, _, _) do
    :error
  end

  @doc """
  Subtract two Quantities, but raise ArgumentError on error

  iex> sub!(~Q[99 problems], ~Q[2 problems])
  ~Q[97 problems]
  """
  @spec sub!(Quantity.t(), Quantity.t(), Quantity.opts()) :: Quantity.t()
  def sub!(a, b, opts \\ []) do
    case sub(a, b, opts) do
      {:ok, result} ->
        result

      :error ->
        raise(ArgumentError,
          message: "#{inspect(a)}, #{inspect(b)}"
        )
    end
  end

  @doc """
  Sum a list of Quantities with identical units. Errors when addition fails or when the list is empty.

  iex> sum([~Q[11.11 DKK], ~Q[22.22 DKK], ~Q[33.33 DKK]])
  {:ok, ~Q[66.66 DKK]}

  iex> sum([~Q[1 EUR], ~Q[2 DKK]])
  :error

  iex> sum([])
  :error
  """
  @spec sum([Quantity.t()], Quantity.opts()) :: {:ok, Quantity.t()} | :error
  def sum(quantities, opts \\ [])

  def sum([], _opts), do: :error

  def sum([%{unit: unit} = first | remaining] = quantities, opts) do
    if Enum.all?(remaining, &(&1.unit == unit)) do
      value = Enum.reduce(remaining, first.value, &Decimal.add(&1.value, &2))
      {:ok, value |> Quantity.new(unit) |> Trace.record(:sum, quantities, opts)}
    else
      :error
    end
  end

  @doc """
  Sum a list of Quantities with identical units. Includes a fallback value.
  The exp and unit will be used to create a Quantity with value 0 if the list is empty.

  iex> sum([~Q[0.11 DKK], ~Q[0.22 DKK], ~Q[0.33 DKK]], -2, "DKK")
  {:ok, ~Q[0.66 DKK]}

  iex> sum([], 0, "DKK")
  {:ok, ~Q[0 DKK]}

  iex> sum([], -2, "DKK")
  {:ok, ~Q[0.00 DKK]}

  iex> sum([~Q[1 EUR], ~Q[2 EUR]], -1, "DKK")
  {:ok, ~Q[3 EUR]}

  iex> sum([~Q[1 EUR], ~Q[2 DKK]], -2, "EUR")
  :error
  """
  @spec sum([Quantity.t()], integer, String.t(), Quantity.opts()) :: {:ok, Quantity.t()} | :error
  def sum(quantities, exp, unit, opts \\ [])

  def sum([], exp, unit, opts), do: {:ok, 0 |> Quantity.new(exp, unit) |> Trace.record(:sum, [], opts)}

  def sum(quantities, _exp, _unit, opts), do: sum(quantities, opts)

  @doc """
  Sum a list of Quantities with identical units, raises ArgumentError on error

  iex> sum!([~Q[123 DKK], ~Q[10 DKK], ~Q[39 DKK]])
  ~Q[172 DKK]
  """
  @spec sum!([Quantity.t()], Quantity.opts()) :: Quantity.t()
  def sum!(quantities, opts \\ []) do
    case sum(quantities, opts) do
      {:ok, result} ->
        result

      :error ->
        raise(ArgumentError,
          message: "#{inspect(quantities)}"
        )
    end
  end

  @doc """
  Sum a list of Quantities with identical units. Includes a fallback value.
  The exp and unit will be used to create a Quantity with value 0 if the list is empty.
  Raises ArgumentError on error.

  iex> sum!([~Q[123 apples], ~Q[10 apples]], 0, "apples")
  ~Q[133 apples]

  iex> sum!([], -2, "DKK")
  ~Q[0.00 DKK]

  iex> sum!([~Q[1 apples], ~Q[2 apples]], -2, "pears")
  ~Q[3 apples]
  """
  @spec sum!([Quantity.t()], integer, String.t(), Quantity.opts()) :: Quantity.t()
  def sum!(quantities, exp, unit, opts \\ []) do
    case sum(quantities, exp, unit, opts) do
      {:ok, result} ->
        result

      :error ->
        raise(ArgumentError,
          message: "#{inspect(quantities)}"
        )
    end
  end

  @doc """
  Divide a Quantity by a scalar or another Quantity

  iex> Quantity.div(~Q[15 $], ~Q[10 banana])
  ~Q[1.5 $/banana]

  iex> Quantity.div(~Q[15 $], ~d[7.5])
  ~Q[2 $]

  iex> Quantity.div(~Q[15 $], 10)
  ~Q[1.5 $]

  iex> Quantity.div(~Q[15 $], ~Q[10 $])
  ~Q[1.5]
  """
  @spec div(Quantity.t(), Quantity.t() | Decimal.t() | integer, Quantity.opts()) :: Quantity.t()
  def div(%Quantity{} = q1, divisor, opts \\ []) do
    q2 = to_quantity(divisor)

    q1.value
    |> Decimal.div(q2.value)
    |> Quantity.new({:div, q1.unit, q2.unit})
    |> Trace.record(:div, [q1, q2], opts)
  end

  @doc """
  Inverse a Quantity, similar to 1/quantity

  iex> Quantity.inverse(~Q[10 DKK/m³])
  ~Q[0.1 m³/DKK]
  """
  @spec inverse(Quantity.t(), Quantity.opts()) :: Quantity.t()
  def inverse(%Quantity{} = quantity, opts \\ []) do
    1
    |> Decimal.new()
    |> Decimal.div(quantity.value)
    |> Quantity.new({:div, 1, quantity.unit})
    |> Trace.record(:inverse, [quantity], opts)
  end

  @doc """
  Multiply a quantity by a scalar or another quantity

  iex> Quantity.mult(~Q[15 $], ~d[4.5])
  ~Q[67.5 $]

  iex> Quantity.mult(~Q[15 $], 4)
  ~Q[60 $]

  iex> Quantity.mult(~Q[15 $], ~Q[4 banana])
  ~Q[60 $*banana]

  iex> Quantity.mult(~Q[15 $/banana], ~Q[4 banana])
  ~Q[60 $]
  """
  @spec mult(Quantity.t(), Quantity.t() | Decimal.t() | integer, Quantity.opts()) :: Quantity.t()
  def mult(%Quantity{} = q1, factor, opts \\ []) do
    q2 = to_quantity(factor)

    q1.value
    |> Decimal.mult(q2.value)
    |> Quantity.new({:mult, q1.unit, q2.unit})
    |> Trace.record(:mult, [q1, q2], opts)
  end

  @doc """
  Round a Quantity to match a precision using the :half_up strategy

  iex> Quantity.round(~Q[1.49 DKK], 1)
  ~Q[1.5 DKK]

  iex> Quantity.round(~Q[0.5 DKK], 2)
  ~Q[0.50 DKK]
  """
  @spec round(Quantity.t(), integer, Quantity.opts()) :: Quantity.t()
  def round(quantity, decimal_count, opts \\ []) do
    quantity.value
    |> Decimal.round(decimal_count, :half_up)
    |> Quantity.new(quantity.unit)
    |> Trace.record(:round, [quantity], opts, decimals: decimal_count)
  end

  @doc """
  Return the absolute value of the Quantity

  iex> Quantity.abs(~Q[-100.0 L])
  ~Q[100.0 L]

  iex> Quantity.abs(~Q[100.0 L])
  ~Q[100.0 L]
  """
  @spec abs(Quantity.t(), Quantity.opts()) :: Quantity.t()
  def abs(quantity, opts \\ []) do
    quantity.value
    |> Decimal.abs()
    |> Quantity.new(quantity.unit)
    |> Trace.record(:abs, [quantity], opts)
  end

  defp to_quantity(%Quantity{} = quantity), do: quantity
  defp to_quantity(%Decimal{} = scalar), do: Quantity.new(scalar, 1)
  defp to_quantity(scalar) when is_integer(scalar), do: Quantity.new(scalar, 0, 1)
end
