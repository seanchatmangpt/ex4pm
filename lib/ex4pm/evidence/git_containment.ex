defmodule Ex4pm.Evidence.GitContainment do
  @moduledoc """
  Real `git` subprocess wrapper for ancestor/ahead-behind containment evidence.

  A small, real wrapper (subprocess-based, real `git` calls -- Chicago
  discipline, no libgit2 binding needed for this scope): `ancestor?/2` (is
  commit A an ancestor of ref B), `ahead_behind/2` (returns
  `%{ahead: n, behind: n}` for two refs, matching the "55 commits ahead, 0
  behind" shape every receipt reports), and `containment_receipt/3` (base,
  qualified_head, final_ref -- returns a receipted map combining both checks,
  directly usable as evidence in a caller's own standing computation).

  No algorithm is reimplemented here -- every call shells out to the real
  `git` binary and parses its real output. Classification: pat-wrapper-over-
  collaborator.
  """

  @doc """
  Returns `true` if `commit` is a real ancestor of `ref`, `false` if it is
  not. Runs `git merge-base --is-ancestor <commit> <ref>` in `opts[:cwd]`
  (default `File.cwd!()`).

  Exit code `0` means ancestor (`true`); exit code `1` means not-an-ancestor
  (`false`) -- both are well-defined outcomes per `git-merge-base(1)`. Any
  other exit code (e.g. one of the refs does not exist) raises, since that is
  a real git error and must never be silently coerced to `false`.
  """
  @spec ancestor?(String.t(), String.t(), keyword()) ::
          boolean() | {:error, {:invalid_git_ref, term()}}
  def ancestor?(commit, ref, opts \\ []) do
    with :ok <- validate_ref(commit),
         :ok <- validate_ref(ref) do
      cwd = Keyword.get(opts, :cwd, File.cwd!())

      case System.cmd("git", ["merge-base", "--is-ancestor", "--end-of-options", commit, ref],
             cd: cwd,
             stderr_to_stdout: true
           ) do
        {_output, 0} ->
          true

        {_output, 1} ->
          false

        {output, status} ->
          raise "git merge-base --is-ancestor #{commit} #{ref} failed with exit #{status}: #{output}"
      end
    end
  end

  @doc """
  Validates a git ref/commit string before it reaches a `git` argv.

  Rejects non-binaries, empty values, a leading `-` (option injection),
  whitespace, control characters and `..` (range syntax is built internally).
  Returns `:ok` or `{:error, {:invalid_git_ref, value}}`.

  ## Examples

      iex> Ex4pm.Evidence.GitContainment.validate_ref("main")
      :ok

      iex> Ex4pm.Evidence.GitContainment.validate_ref("--output=/tmp/x")
      {:error, {:invalid_git_ref, "--output=/tmp/x"}}
  """
  @spec validate_ref(term()) :: :ok | {:error, {:invalid_git_ref, term()}}
  def validate_ref(ref) when is_binary(ref) do
    if ref != "" and not String.starts_with?(ref, "-") and not String.contains?(ref, "..") and
         not Regex.match?(~r/[\x00-\x20\x7f]/, ref) and String.valid?(ref) do
      :ok
    else
      {:error, {:invalid_git_ref, ref}}
    end
  end

  def validate_ref(other), do: {:error, {:invalid_git_ref, other}}

  @doc """
  Returns `%{ahead: n, behind: n}` for `base_ref...target_ref`, computed from
  a real `git rev-list --left-right --count <base_ref>...<target_ref>` call
  in `opts[:cwd]` (default `File.cwd!()`).

  Matches git's own `--left-right` semantics for `base...target`: the left
  (base-only) count is `behind`, the right (target-only) count is `ahead`.
  """
  @spec ahead_behind(String.t(), String.t(), keyword()) ::
          %{ahead: non_neg_integer(), behind: non_neg_integer()}
          | {:error, {:invalid_git_ref, term()}}
  def ahead_behind(base_ref, target_ref, opts \\ []) do
    with :ok <- validate_ref(base_ref),
         :ok <- validate_ref(target_ref) do
      cwd = Keyword.get(opts, :cwd, File.cwd!())
      range = "#{base_ref}...#{target_ref}"

      case System.cmd("git", ["rev-list", "--left-right", "--count", "--end-of-options", range],
             cd: cwd
           ) do
        {output, 0} ->
          [behind_str, ahead_str] =
            output
            |> String.trim()
            |> String.split("\t")

          %{ahead: String.to_integer(ahead_str), behind: String.to_integer(behind_str)}

        {output, status} ->
          raise "git rev-list --left-right --count #{range} failed with exit #{status}: #{output}"
      end
    end
  end

  @doc """
  Combines `ancestor?/2` and `ahead_behind/2` into one real evidence map,
  directly usable as evidence in a caller's own standing computation.

  `contained` is `true` iff `qualified_head` is a real ancestor of
  `final_ref` AND `ahead_behind(qualified_head, final_ref).behind == 0`
  (i.e. nothing on `qualified_head` is missing from `final_ref`).
  """
  @spec containment_receipt(String.t(), String.t(), String.t(), keyword()) ::
          map() | {:error, {:invalid_git_ref, term()}}
  def containment_receipt(base, qualified_head, final_ref, opts \\ []) do
    with :ok <- validate_ref(base),
         qualified_head_ancestor when is_boolean(qualified_head_ancestor) <-
           ancestor?(qualified_head, final_ref, opts),
         %{} = ahead_behind_map <- ahead_behind(qualified_head, final_ref, opts) do
      %{
        base: base,
        qualified_head: qualified_head,
        final_ref: final_ref,
        qualified_head_ancestor: qualified_head_ancestor,
        ahead_behind: ahead_behind_map,
        contained: qualified_head_ancestor and ahead_behind_map.behind == 0
      }
    end
  end
end
