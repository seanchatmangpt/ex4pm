defmodule Ex4pm.PathConfinement do
  @moduledoc """
  Pure-ish path confinement: decides whether a path, after `Path.absname/1` and
  OS-semantics symlink resolution (`..` pops the resolved accumulator, never collapsed
  lexically), lies inside one of a set of allowed roots.

  A path equal to a root, or beneath it, is confined; `..` escapes and symlinks that
  point outside the root are refused. More than 32 symlink hops is refused with
  `{:error, :eloop}` (fail-closed).

  ## Examples

      iex> Ex4pm.PathConfinement.within?("/a/b/../c", "/a")
      true

      iex> Ex4pm.PathConfinement.within?("/a/../etc/passwd", "/a")
      false

      iex> Ex4pm.PathConfinement.within?("/ab/c", "/a")
      false
  """

  @max_links 32

  @doc """
  True when `path` resolves inside `root`. Fails closed: a path or root whose symlink
  chain exceeds the link budget is never within anything.
  """
  @spec within?(Path.t(), Path.t()) :: boolean()
  def within?(path, root) do
    with {:ok, p} <- resolve_checked(path),
         {:ok, r} <- resolve_checked(root) do
      inside?(p, r)
    else
      {:error, :eloop} -> false
    end
  end

  @doc """
  Returns `{:ok, resolved_path}` when `path` is inside any of `roots`;
  `{:error, :eloop}` when its symlink chain exceeds the link budget; else
  `{:error, {:path_outside_roots, absolute_path}}`.
  """
  @spec confine(Path.t(), Path.t() | [Path.t()]) ::
          {:ok, Path.t()} | {:error, :eloop | {:path_outside_roots, Path.t()}}
  def confine(path, roots) do
    case resolve_checked(path) do
      {:ok, p} ->
        if Enum.any?(List.wrap(roots), &within?(p, &1)) do
          {:ok, p}
        else
          {:error, {:path_outside_roots, Path.absname(path)}}
        end

      {:error, :eloop} = error ->
        error
    end
  end

  @doc """
  Makes `path` absolute and resolves symlinks in every existing component with OS
  semantics: `..` pops the already-resolved accumulator (never collapsed lexically
  before symlinks are followed), including inside symlink targets.

  Returns `{:error, :eloop}` when more than #{@max_links} symlinks must be followed.
  """
  @spec resolve_checked(Path.t()) :: {:ok, Path.t()} | {:error, :eloop}
  def resolve_checked(path) do
    [first | rest] = path |> Path.absname() |> Path.split()
    walk(first, rest, @max_links)
  end

  @doc """
  Like `resolve_checked/1` but returns the path directly; raises `ArgumentError` on
  link-budget exhaustion rather than returning an unresolved path.
  """
  @spec resolve(Path.t()) :: Path.t()
  def resolve(path) do
    case resolve_checked(path) do
      {:ok, resolved} -> resolved
      {:error, :eloop} -> raise ArgumentError, "too many symbolic links: #{path}"
    end
  end

  defp inside?(p, r), do: p == r or String.starts_with?(p, String.trim_trailing(r, "/") <> "/")

  defp walk(acc, [], _links), do: {:ok, acc}
  defp walk(acc, ["." | rest], links), do: walk(acc, rest, links)
  defp walk(acc, [".." | rest], links), do: walk(Path.dirname(acc), rest, links)

  defp walk(acc, [seg | rest], links) do
    candidate = Path.join(acc, seg)

    case File.read_link(candidate) do
      {:ok, _target} when links == 0 ->
        {:error, :eloop}

      {:ok, target} ->
        case Path.split(target) do
          ["/" | segs] -> walk("/", segs ++ rest, links - 1)
          segs -> walk(acc, segs ++ rest, links - 1)
        end

      _ ->
        walk(candidate, rest, links)
    end
  end
end
