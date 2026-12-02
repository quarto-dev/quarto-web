--- MC Schema Check - Runtime schema checks for Quarto extensions
--- @module "schema-check"
--- @license MIT
--- @copyright 2026 Mickaël Canouil
--- @author Mickaël Canouil
---
--- Holds the wiring that every extension would otherwise copy: read the schema
--- once, check the document configuration against it, check one shortcode call
--- against it, and report what it finds through `logging`.
---
--- The schema is `_schema.yml` beside the entry point that runs. An extension
--- whose entry points sit in a subdirectory names its own path instead, with
--- `'../_schema.yml'` for one level down.
---
--- The validator arrives as an argument rather than through `require`. A
--- vendored copy of this module then knows nothing about where the validator
--- was vendored, so the two sources stay independent. The validator must
--- provide `load_schema`, `validate`, `validate_shortcode`,
--- `extract_meta_options`, `validate_attributes`, `validate_format`,
--- `validate_cells` and `validate_element`.
---
--- The last four are newer than the rest of that list, so a validator
--- vendored before one of them exists is reported rather than called. The
--- others are required outright and a validator without one of them raises.
--- `validate_element` arrived in Quarto Wizard schema 2.5.0.
---
--- `validate_format` must also be the one that reads the top level of the
--- metadata, which is Quarto Wizard 3.6.0 or newer. An older one looks for the
--- format name as a metadata key, which a document never has, so it would
--- report nothing whatever the document wrote.
---
--- Nothing here stops a render unless the environment variable
--- `QUARTO_SCHEMA_STRICT` is `1`. A schema is configuration, and a fault in the
--- configuration must not remove the document. Strict mode is for the CI of an
--- extension's own repository, where a finding of an error kind must fail the
--- build. Authors never set it.

local M = {}

--- Load a sibling module from the same directory as this file.
--- @param filename string The sibling module filename (e.g., 'string.lua')
--- @return table The loaded module
local function load_sibling(filename)
  local name = filename:gsub('%.lua$', '')
  if not (debug and debug.getinfo) then
    -- q2 has no `debug` library, and its `require` looks in the directory of
    -- the module being loaded first.
    return require(name)
  end
  local source = debug.getinfo(1, 'S').source:sub(2)
  local dir = source:match('(.*[/\\])') or ''
  -- Outside a Quarto filter, which adds a searcher for absolute paths,
  -- `require` reads each dot of a module name as a directory separator, so
  -- it cannot load from a path such as `.worktrees/` or `../`. The module is
  -- kept under the key that `require` uses, so a consumer that requires it
  -- shares the same instance.
  local key = dir .. name
  if package.loaded[key] == nil then
    package.loaded[key] = dofile(dir .. filename)
  end
  return package.loaded[key]
end

--- Load required modules
local log = load_sibling('logging.lua')
local str = load_sibling('string.lua')

-- ============================================================================
-- KINDS
-- ============================================================================

--- The level each kind of finding is reported at, and whether it ends a render
--- in strict mode. This is the only place either is decided, so a later change
--- to what an extension must correct is a change to this table and nothing
--- else.
---
--- The levels are what authors see, and outside strict mode no finding stops a
--- render. A finding is a warning, with two exceptions. An unreadable schema is
--- an error, because no check runs after it. A missing required argument is an
--- error, because the shortcode renders nothing without it, which is the one
--- finding that changes the document.
---
--- A rejected document option keeps the error level it has today: it names a
--- value the extension cannot use, and the author has to correct it. A rejected
--- format option is the same finding about the same document, one section over,
--- so it takes the same level.
---
--- A finding about an element's attribute is a warning instead. The attribute
--- stays on the element whatever the schema says, so the rendered output does
--- not change because of it, which is the reason a shortcode attribute is a
--- warning too. A cell option is the same: this module reports it and hands
--- the options back, and the cell renders whatever the finding says.
---
--- `misuse` is the one kind that is not about the document. It reports a fault
--- in the extension calling this module, and it is an error because the caller
--- is handed no value and would otherwise carry on with nil.
---
--- `outdated_validator` reports a vendored validator that lacks a function this
--- module calls. It is an error, because a whole section goes unchecked.
---
--- `strict` marks the kinds that end a render in strict mode, whatever their
--- level: every kind except the warning kinds.
--- @type table<string, {level: string, strict: boolean}>
local KINDS = {
  schema = { level = 'error', strict = true },
  option_error = { level = 'error', strict = true },
  option_warning = { level = 'warning', strict = false },
  call_error = { level = 'warning', strict = true },
  call_warning = { level = 'warning', strict = false },
  missing_argument = { level = 'error', strict = true },
  misuse = { level = 'error', strict = true },
  attribute_error = { level = 'warning', strict = true },
  attribute_warning = { level = 'warning', strict = false },
  format_error = { level = 'error', strict = true },
  format_warning = { level = 'warning', strict = false },
  cell_error = { level = 'warning', strict = true },
  cell_warning = { level = 'warning', strict = false },
  outdated_validator = { level = 'error', strict = true },
}

--- The reporting function for each level.
--- @type table<string, function>
local REPORTERS = {
  error = log.log_error,
  warning = log.log_warning,
}

-- A level with no reporter is the mistake a change to `KINDS` makes, and it
-- is caught here, at load, rather than at the one render that reaches that kind
-- of finding.
for kind, entry in pairs(KINDS) do
  assert(REPORTERS[entry.level] ~= nil,
    string.format('schema-check: "%s" maps to the unknown level "%s"', kind, tostring(entry.level)))
end

-- ============================================================================
-- PRIVATE HELPERS
-- ============================================================================

--- Read an attribute value with a surrounding quote pair removed.
--- Quarto's body parser strips those quotes before the value reaches the
--- shortcode, but the parser it uses for a text or attribute string hands the
--- raw token over instead, so `aria-hidden='true'` arrives as the five
--- character string `'true'`. Stripping here is what makes a quoted and an
--- unquoted value check as the same thing.
--- @param kwargs table<string, any> Key-value options for the call
--- @param key string The attribute name to read
--- @return string
local function attr_value(kwargs, key)
  --- @type string
  local value = str.stringify(kwargs[key])
  --- @type string
  local quote = value:sub(1, 1)
  if #value > 1 and (quote == '"' or quote == "'") and value:sub(-1) == quote then
    return value:sub(2, -2)
  end
  return value
end

--- Copy a value, and every table inside it, all the way down.
--- The copy exists so that a caller writing into what it received cannot
--- change what every later reader of the same checker sees.
---
--- The depth comes from the schema format, not from the schemas written so
--- far. The vocabulary allows `type: array` and `type: object`, and the
--- validator compiles a declared `default` by coercing it against that type
--- and returning it untouched once it already matches. Any option declaring a
--- collection type with a literal default therefore resolves to a Lua table,
--- at whatever depth the schema nests it, so a copy one level deep would hand
--- two callers the same inner table and leave the fault one level down.
---
--- A table already copied on this walk is reused rather than copied again,
--- which keeps shared structure shared and makes a cycle terminate. A schema
--- file cannot express a cycle, because the validator's parser refuses anchors
--- and aliases, but the validator is injected and what it returns is not this
--- module's to assume.
--- @param value any The value to copy
--- @param seen table|nil Tables already copied on this walk
--- @return any
local function deep_copy(value, seen)
  if type(value) ~= 'table' then
    return value
  end
  seen = seen or {}
  if seen[value] ~= nil then
    return seen[value]
  end
  --- @type table
  local copy = {}
  seen[value] = copy
  for key, item in pairs(value) do
    copy[key] = deep_copy(item, seen)
  end
  return copy
end

--- Flatten a call's named options to plain strings for the validator.
--- @param kwargs table<string, any> Key-value options for the call
--- @return table<string, string>
local function plain_kwargs(kwargs)
  --- @type table<string, string>
  local plain = {}
  for key in pairs(kwargs) do
    plain[tostring(key)] = attr_value(kwargs, key)
  end
  return plain
end

-- ============================================================================
-- CHECKER
-- ============================================================================

--- @class Checker
--- @field validator table The validator the caller injected
--- @field extension string The extension name every message carries
--- @field schema table|nil The parsed schema, nil when it could not be read
--- @field defaults table<string, any> The defaults the schema declares
--- @field resolved table|nil The three tables the configuration resolves to
--- @field options_checked boolean Whether the configuration was already checked
--- @field meta table|nil The metadata `options` was given, which `format` reads
--- @field formats table<string, table> What each format checked so far resolved to
--- @field unavailable table<string, boolean> Validator functions already reported missing
--- @field strict boolean Whether strict mode is on
--- @field failed boolean Whether the current check reported a strict finding
--- @field has_attributes boolean Whether the schema has an `attributes` section
local Checker = {}
Checker.__index = Checker

--- Report one finding at the level its kind is mapped to.
--- A kind with no entry in `KINDS` is a fault in this module, and it says so
--- rather than reporting the finding at a level nobody chose. It is reported
--- rather than raised, because a fault here must not remove a document.
---
--- In strict mode, a strict kind, or a kind with no entry, is logged as an
--- error and marks the check as failed. `_settle` ends the render once the
--- check has reported everything it found.
--- @param kind string A key of `KINDS`
--- @param message string The message to report
--- @return nil
function Checker:_report(kind, message)
  --- @type table|nil
  local entry = KINDS[kind]
  if entry == nil then
    log.log_error(self.extension, string.format(
      'schema-check has no severity for "%s": %s', tostring(kind), message))
    self.failed = self.failed or self.strict
    return
  end
  if self.strict and entry.strict then
    log.log_error(self.extension, message)
    self.failed = true
    return
  end
  REPORTERS[entry.level](self.extension, message)
end

--- End the render with exit status 1 if the check that just ran reported a
--- strict finding, and otherwise hand back what the check returns. Each public
--- check returns through here, so it logs every finding before the one exit.
--- It exits rather than raises, because Quarto 1 logs an error raised in a
--- filter and still renders the document.
--- @param ... any What the check returns
--- @return any ...
function Checker:_settle(...)
  if self.failed then
    self.failed = false
    os.exit(1)
  end
  return ...
end

--- Report a validator's errors and warnings under one kind's pair of levels.
--- @param kind string The prefix of a `<kind>_error` and `<kind>_warning` pair in `KINDS`
--- @param errors string[] The validator's errors
--- @param warnings string[] The validator's warnings
--- @return nil
function Checker:_report_findings(kind, errors, warnings)
  for _, message in ipairs(errors) do
    self:_report(kind .. '_error', message)
  end
  for _, message in ipairs(warnings) do
    self:_report(kind .. '_warning', message)
  end
end

--- Whether the validator provides one function, reporting it once if not.
---
--- `validate_attributes`, `validate_format`, `validate_cells` and
--- `validate_element` are newer than the rest of the contract, so a validator vendored before one of them exists
--- satisfies everything else and still lacks them. Calling one raises, and a raise removes the
--- document, which is the one thing this module promises not to do.
---
--- It is reported once for the render rather than once for each caller. A
--- filter reaches these for every element and every format it handles, and the
--- condition is a fact about the vendored pair, so the second message says
--- nothing the first did not.
--- @param name string The function the caller is about to use
--- @return boolean available
function Checker:_provides(name)
  if type(self.validator[name]) == 'function' then
    return true
  end
  if not self.unavailable[name] then
    self.unavailable[name] = true
    self:_report('outdated_validator', string.format(
      'schema-check: the validator provides no `%s`, so nothing was checked with it', name))
  end
  return false
end

--- Check the document configuration and return what it resolves to. The check
--- runs once, so an extension can ask on every shortcode without repeating the
--- messages.
---
--- The defaults come first, because that is what most extensions want, and
--- because the schema is the one place they are written. They come from a
--- second pass over an empty table, which yields the declared defaults alone.
---
--- The second return holds three tables, because they answer different
--- questions:
---   provided  what the document actually set, which is the only way to tell
---             a deliberate `false` or `0` from an absent key,
---   merged    the same values with coercion and defaults applied,
---   defaults  the schema defaults on their own.
--- It is nil when there is nothing to resolve against, so an extension can
--- tell an unreadable schema from a document that set nothing.
---
--- The defaults are a fresh copy on every call, so a caller may treat them as
--- its own. The tables inside the second return are the checker's, and every
--- later reader of the same checker sees them, so they must not be written to.
---
--- Only the first call reads `meta`. A later call returns what the first one
--- resolved, whatever it is handed. A caller that needs a second document
--- checked builds a second checker.
---
--- The argument cannot be read on a later call without losing the single check
--- this function promises. Quarto hands a shortcode a new metadata table on
--- every call, and the content is the same each time. A checker that read it
--- again repeats every finding once per shortcode.
--- @param meta table<string, any> Document metadata, read on the first call only
--- @return table<string, any> defaults A copy of the defaults, empty when there is no schema
--- @return table|nil resolved {provided, merged, defaults}, nil when there is no schema
function Checker:options(meta)
  if self.options_checked then
    return self:_settle(deep_copy(self.defaults), self.resolved)
  end
  self.options_checked = true
  -- Kept for `format`, which reads the same document. Quarto merges the options
  -- of the selected format into the top level of this table, so the format
  -- check has nowhere else to read them from.
  self.meta = meta

  --- @type table|nil
  local loaded = self.schema
  -- The validator is injected from an independent source, so the shape of what
  -- it returns is not this module's to assume. `call` makes the same allowance
  -- for `shortcodes` one field over.
  if loaded == nil or next(loaded.options or {}) == nil then
    return self:_settle(deep_copy(self.defaults), self.resolved)
  end

  --- @type table<string, any>
  local provided = self.validator.extract_meta_options(meta, self.extension)
  local valid, errors, warnings, merged = self.validator.validate(provided, loaded.options)

  for _, message in ipairs(warnings) do
    self:_report('option_warning', message)
  end
  if not valid then
    for _, message in ipairs(errors) do
      self:_report('option_error', message)
    end
  end

  local _, _, _, defaults = self.validator.validate({}, loaded.options, { unknown = 'ignore' })
  self.defaults = defaults or {}
  self.resolved = { provided = provided, merged = merged, defaults = self.defaults }

  return self:_settle(deep_copy(self.defaults), self.resolved)
end

--- Read what one option resolves to, after `options` has run.
---
--- This is the value the schema decides, not the text the document holds. An
--- extension that reads the metadata itself has to decide what counts as true,
--- and each one that did decided something different, so `enabled: no` turned
--- one filter off and left another on. Here the schema is the only answer: the
--- validator coerces the written value toward the declared type, and a key the
--- document never set resolves to its declared default.
---
--- It answers nil when there is no schema, which the checker has already
--- reported once. A key the schema does not declare answers nil as well,
--- because a schema that omits an option is the author's statement that the
--- extension does not have it.
--- @param key string The option name, as the schema declares it
--- @return any value The resolved value, nil when there is nothing to resolve
function Checker:option(key)
  if type(key) ~= 'string' then
    self:_report('misuse', string.format(
      'schema-check: the key given to `option` must be a string, got %s', type(key)))
    return self:_settle(nil)
  end
  if not self.options_checked then
    self:_report('misuse', string.format(
      'schema-check: `option("%s")` was called before `options`', key))
    return self:_settle(nil)
  end
  if self.resolved == nil then
    return self:_settle(nil)
  end
  return self:_settle(self.resolved.merged[key])
end

--- Check a table of attributes against one named group of the `attributes`
--- section and `_any`, and return what they resolve to. A filter that holds a
--- Pandoc element calls `element` instead, which picks the groups from the
--- element itself.
---
--- The section declares a map of groups. A group is named after the element it
--- describes, such as `Header` or `CodeBlock`, or after the class the extension
--- gives it, such as `modal`. `_any` is the group every element takes, and it
--- is additive rather than an alternative: quarto-revealjs-tabset declares
--- `panel-tabset` for a tabset's own attributes and `_any` for one that any
--- slide can carry, and an element can meet both.
---
--- So both apply, and the named group runs last, over what `_any` resolved. The
--- validator hands an undeclared attribute straight back, so chaining the two
--- passes is the whole of the merge and there is no rule here about which group
--- wins. The one that declares the attribute decides it.
---
--- This reports only. The attribute stays on the element whatever the schema
--- says, so nothing about the rendered output changes, which is why a finding
--- here is a warning as it is for a shortcode attribute.
--- The attributes may arrive as Pandoc's `AttributeList` rather than as a
--- table, which is what an element filter holds, so nothing here assumes a
--- plain table. The validator reads them with `pairs`, which both answer.
--- @param attributes table<string, any> The element's attributes
--- @param group string|nil The element's own group, nil when it has none
--- @return table<string, any>|nil resolved The attributes with the schema applied
function Checker:attributes(attributes, group)
  if group ~= nil and type(group) ~= 'string' then
    self:_report('misuse', string.format(
      'schema-check: the group given to `attributes` must be a string, got %s', type(group)))
    return self:_settle(nil)
  end

  attributes = attributes or {}

  if not self.has_attributes then
    return self:_settle(attributes)
  end

  if not self:_provides('validate_attributes') then
    return self:_settle(attributes)
  end

  --- @type table<string, any>
  local resolved = attributes
  -- `_any` is the group every element takes, so a caller that names it has
  -- already asked for the only pass there is. Running the list would report
  -- each of its findings twice for every element handed over.
  local groups = (group == nil or group == '_any') and { '_any' } or { '_any', group }
  for _, name in ipairs(groups) do
    local _, errors, warnings, merged =
      self.validator.validate_attributes(resolved, name, self.schema)
    self:_report_findings('attribute', errors, warnings)
    resolved = merged
  end
  return self:_settle(resolved)
end

--- Check one element's attributes against every group of the `attributes`
--- section that applies to it, and return what they resolve to.
---
--- The validator picks the groups from the element: one for each of its
--- classes, in the element's order, then the group named after the identifier
--- prefix, then the element type, then `_any`. The first group that declares an
--- attribute decides it. A class with no group adds nothing.
---
--- This reports only, as `attributes` does, and an undeclared attribute is
--- ignored, because an element carries attributes from Quarto and from other
--- filters.
--- @param el table A Pandoc element with `t`, `classes`, `identifier` and `attributes`
--- @return table<string, any>|nil resolved The attributes with the schema applied
--- @usage local attributes = checker:element(div)
function Checker:element(el)
  if type(el) ~= 'table' and type(el) ~= 'userdata' then
    self:_report('misuse', string.format(
      'schema-check: `element` needs a Pandoc element, got %s', type(el)))
    return self:_settle(nil)
  end

  --- @type table<string, any>
  local attributes = el.attributes or {}

  if not self.has_attributes then
    return self:_settle(attributes)
  end
  if not self:_provides('validate_element') then
    return self:_settle(attributes)
  end

  local _, errors, warnings, merged =
    self.validator.validate_element(el.t, el.classes, el.identifier, attributes, self.schema)
  self:_report_findings('attribute', errors, warnings)
  return self:_settle(merged)
end

--- Check one code cell's comment-pipe options against the `cells` section, and
--- return what they resolve to.
---
--- The section is keyed by cell language, so an extension that handles `typst`
--- cells checks those cells and nothing else. Checking them under `attributes`
--- would also match a `{.typst}` block that only displays code, which carries
--- the same class and none of the same options.
---
--- The validator matches the language and leaves Quarto's own options, such as
--- `label` and `echo`, alone, because they share the same `#|` and `//|`
--- lines. A language the schema does not declare hands the options back.
---
--- This reports only, as `attributes` does. The cell renders whatever the
--- finding says, so a finding here is a warning.
--- @param options table<string, any> The cell's comment-pipe options
--- @param language string The cell language, as the schema declares it
--- @return table<string, any>|nil resolved The options with the schema applied
function Checker:cells(options, language)
  if type(language) ~= 'string' then
    self:_report('misuse', string.format(
      'schema-check: the language given to `cells` must be a string, got %s', type(language)))
    return self:_settle(nil)
  end

  options = options or {}

  --- @type table|nil
  local loaded = self.schema
  if loaded == nil or next(loaded.cells or {}) == nil then
    return self:_settle(options)
  end
  if not self:_provides('validate_cells') then
    return self:_settle(options)
  end

  local _, errors, warnings, merged =
    self.validator.validate_cells(options, language, loaded)
  self:_report_findings('cell', errors, warnings)
  return self:_settle(merged)
end

--- Check one output format's options against the `formats` section, and return
--- what they resolve to.
---
--- Quarto merges the options of the selected format into the top level of the
--- document metadata, and the format name is never a key there. So this reads
--- the metadata `options` was given, and it must be called after `options`.
---
--- The extension names its own format, as it names an attribute group. A format
--- name such as `letter-pdf` is a name the extension contributes, and nothing
--- here can work out which of several declared formats a render selected.
---
--- The answer is kept, so a filter that asks again in the same render gets the
--- same table and the findings are reported once.
--- @param name string The format name, as the schema declares it
--- @return table<string, any>|nil resolved The format's options, nil when there is nothing to resolve
function Checker:format(name)
  if type(name) ~= 'string' then
    self:_report('misuse', string.format(
      'schema-check: the name given to `format` must be a string, got %s', type(name)))
    return self:_settle(nil)
  end
  if not self.options_checked then
    self:_report('misuse', string.format(
      'schema-check: `format("%s")` was called before `options`', name))
    return self:_settle(nil)
  end
  if self.formats[name] ~= nil then
    return self:_settle(self.formats[name])
  end

  --- @type table|nil
  local loaded = self.schema
  if loaded == nil or next(loaded.formats or {}) == nil then
    return self:_settle(nil)
  end
  if not self:_provides('validate_format') then
    return self:_settle(nil)
  end

  local _, errors, warnings, merged =
    self.validator.validate_format(self.meta, name, loaded)
  self:_report_findings('format', errors, warnings)

  self.formats[name] = merged
  return self:_settle(merged)
end

--- Check one shortcode call against its entry in the schema.
--- This reports only. Nothing about the rendered output changes, so an
--- unrecognised attribute is surfaced rather than dropped.
---
--- The result tells the caller whether a required argument was missing. The
--- missing argument is already reported, so a caller that returns early on
--- `false` must not report it again.
--- @param name string Shortcode name
--- @param args table<integer, any> Positional arguments
--- @param kwargs table<string, any> Key-value options for the call
--- @return boolean complete `false` when a required argument is missing, `true` otherwise
--- @usage if not checker:call('iconify', args, kwargs) then return pandoc.Null() end
function Checker:call(name, args, kwargs)
  --- @type table|nil
  local loaded = self.schema
  if loaded == nil then return self:_settle(true) end

  --- @type table|nil
  local entry = loaded.shortcodes and loaded.shortcodes[name]
  if entry == nil then return self:_settle(true) end

  args = args or {}
  kwargs = kwargs or {}

  --- @type table<integer, string>
  local positional = {}
  for index, value in ipairs(args) do
    positional[index] = str.stringify(value)
  end

  local _, errors, warnings = self.validator.validate_shortcode(
    name, positional, plain_kwargs(kwargs), entry)

  for _, message in ipairs(warnings) do
    self:_report('call_warning', message)
  end

  -- A required argument that is absent is read here rather than out of the
  -- validator's findings, because the validator reports a nested argument
  -- fault under one `arguments` entry, which cannot tell a missing argument
  -- from a malformed one.
  --- @type table<integer, table>
  local missing = {}
  for index, argument in ipairs(entry.arguments or {}) do
    if argument.required == true and str.is_empty(positional[index]) then
      missing[#missing + 1] = argument
    end
  end

  if #missing > 0 then
    -- The only message about the missing argument: the schema's own `required`
    -- wording says the same thing, and reporting both would state one fault
    -- twice at two severities. Attribute warnings above still stand, and every
    -- other finding about this call is secondary to there being no output.
    for _, argument in ipairs(missing) do
      --- The example comes from the schema, so that each shortcode carries its
      --- own rather than this message naming one shortcode for all of them.
      --- @type string
      local advice = ''
      local example = type(argument.examples) == 'table' and argument.examples[1] or nil
      if example ~= nil then
        advice = string.format(' For example: {{< %s %s >}}.', name, tostring(example))
      end
      self:_report('missing_argument', string.format(
        'The "%s" shortcode needs its "%s" argument.%s', name, argument.name, advice))
    end
    return self:_settle(false)
  end

  for _, message in ipairs(errors) do
    self:_report('call_error', message)
  end
  return self:_settle(true)
end

-- ============================================================================
-- PUBLIC API
-- ============================================================================

--- Build a checker for one extension, reading its schema once.
--- A schema that cannot be read is reported, and the checker it returns does
--- nothing: `options` gives an empty table and `call` gives no message.
---
--- The checker reads `QUARTO_SCHEMA_STRICT` once, here, so one render sees one
--- value. Strict mode is on only when the variable is exactly `1`.
---
--- The path is resolved with `quarto.utils.resolve_path`, which answers
--- relative to the entry point that is running rather than to the extension
--- directory. An entry point in a subdirectory therefore has to say where the
--- schema is, and the checker it builds belongs at file scope, so that the
--- schema is read once for the render and not once for each call.
--- @param validator table The validator, with `load_schema`, `validate`,
---   `validate_shortcode`, `extract_meta_options`, `validate_attributes`,
---   `validate_format`, `validate_cells` and `validate_element`
--- @param extension_name string The extension name every message carries
--- @param schema_path string|nil The schema to read, relative to the entry
---   point that is running. Defaults to `_schema.yml`.
--- @return Checker
--- @usage local checker = M.new(validator, 'iconify', '../_schema.yml')
function M.new(validator, extension_name, schema_path)
  --- @type Checker
  local checker = setmetatable({
    validator = validator,
    extension = extension_name,
    schema = nil,
    defaults = {},
    resolved = nil,
    options_checked = false,
    meta = nil,
    formats = {},
    unavailable = {},
    strict = os.getenv('QUARTO_SCHEMA_STRICT') == '1',
    failed = false,
    has_attributes = false,
  }, Checker)

  -- The default is chosen here rather than in the signature, so a caller that
  -- passes two arguments reads the same file it read before this argument
  -- existed.
  local loaded, err = validator.load_schema(
    quarto.utils.resolve_path(schema_path or '_schema.yml'))
  if err then
    checker:_report('schema', err)
  else
    checker.schema = loaded
    -- The validator is injected from an independent source, so the shape of
    -- what it returns is not this module's to assume.
    checker.has_attributes = type(loaded) == 'table' and type(loaded.attributes) == 'table'
      and next(loaded.attributes) ~= nil
  end
  checker:_settle()

  return checker
end

-- ============================================================================
-- MODULE EXPORT
-- ============================================================================

return M
