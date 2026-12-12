import { Plus, Trash2, X } from "lucide-react";
import { useState } from "react";
import type { DraftProduct, ValidationErrors } from "../../../lib/productDraft";
import {
  addValue, holdsSecondOption, optionCount, optionList, removeOption, removeValue, renameValue, valueProblem, type Option,
} from "../../../lib/variantOptions";
import { FieldError, Label } from "./fields";
import { inputCls } from "./styles";

export type OptionsChange = Pick<DraftProduct, "variants" | "option_names">;

interface Props {
  draft: DraftProduct;
  isEdit: boolean;
  errors: ValidationErrors;
  onChange: (change: OptionsChange) => void;
}

// One value of an option, taken on Enter or on leaving the box; a refused one stays to be fixed.
function ValueInput({ value, label, placeholder, disabled, onCommit }: {
  value: string; label: string; placeholder?: string; disabled: boolean; onCommit: (text: string) => string | null;
}) {
  const [text, setText] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  const commit = () => {
    if (text === null) return;
    const refused = text.trim() ? onCommit(text) : null;
    setProblem(refused);
    if (!refused) setText(null);
  };

  return (
    <div className="flex-1">
      <input
        type="text"
        aria-label={label}
        placeholder={placeholder}
        value={text ?? value}
        disabled={disabled}
        onChange={(e) => { setText(e.target.value); setProblem(null); }}
        onBlur={commit}
        onKeyDown={(e) => {
          if (e.key !== "Enter") return;
          e.preventDefault();
          commit();
        }}
        className={inputCls(!!problem)}
      />
      <FieldError error={problem ?? undefined} />
    </div>
  );
}

function OptionCard({ option, waitsFor, locked, isEdit, error, onName, onAdd, onRename, onRemoveValue, onRemove }: {
  option: Option; waitsFor?: string; locked: boolean; isEdit: boolean; error: boolean;
  onName: (name: string) => void; onAdd: (value: string) => string | null; onRename: (from: string, to: string) => string | null;
  onRemoveValue: (value: string) => void; onRemove: () => void;
}) {
  // The name box emptied but not yet left: the option keeps its name until then.
  const [cleared, setCleared] = useState(false);
  const which = option.slot === 0 ? "First" : "Second";
  const name = option.name.trim() || `${which.toLowerCase()} option`;

  return (
    <div role="group" aria-label={`${which} option`} className="mb-3 rounded-xl border border-slate-100 p-4">
      <div className="flex items-center gap-2">
        <input
          type="text"
          aria-label={`${which} option name`}
          placeholder={option.slot === 0 ? "e.g. Size" : "e.g. Colour"}
          maxLength={30}
          value={cleared ? "" : option.name}
          disabled={!isEdit}
          onChange={(e) => {
            setCleared(!e.target.value.trim());
            if (e.target.value.trim()) onName(e.target.value);
          }}
          onBlur={() => {
            if (!cleared) return;
            setCleared(false);
            if (option.values.length === 0) onRemove();
          }}
          className={inputCls(error)}
        />
        {isEdit && (
          <button type="button" onClick={onRemove} disabled={option.values.length > 1} aria-label={`Remove the ${name}`}
            title={option.values.length > 1 ? "Remove its other values first" : "Remove this option"}
            className="rounded-lg p-2 text-rose-400 hover:bg-rose-50 hover:text-rose-600 disabled:cursor-not-allowed disabled:opacity-30">
            <Trash2 className="h-4 w-4" />
          </button>
        )}
      </div>

      <div className="mt-3 grid grid-cols-2 gap-2 pl-4 sm:grid-cols-3">
        {option.values.map((value) => (
          <div key={value} className="flex items-start gap-2">
            <ValueInput value={value} label={`${name} value ${value}`} disabled={!isEdit} onCommit={(text) => onRename(value, text)} />
            {isEdit && (
              <button type="button" onClick={() => onRemoveValue(value)} disabled={locked} aria-label={`Remove ${value}`}
                title={locked ? "Remove the whole option instead" : `Remove ${value}`}
                className="mt-2 rounded-lg p-2 text-slate-400 hover:bg-slate-100 hover:text-slate-700 disabled:cursor-not-allowed disabled:opacity-30">
                <X className="h-4 w-4" />
              </button>
            )}
          </div>
        ))}
        {isEdit && (
          <div className="flex items-start gap-2">
            <ValueInput value="" label={`Add a value to ${name}`} disabled={!option.name.trim() || !!waitsFor}
              placeholder={waitsFor ? `Add values to ${waitsFor} first` : "Add a value and press Enter"} onCommit={onAdd} />
          </div>
        )}
      </div>
    </div>
  );
}

/** The options a product is chosen by and their values; variants are made from them. */
export default function OptionsEditor({ draft, isEdit, errors, onChange }: Props) {
  const names = [draft.option_names?.[0] ?? "", draft.option_names?.[1] ?? ""];
  const variants = draft.variants ?? [];
  const named = optionCount(names);
  const options = optionList(variants, names);
  // An option being added has no name yet, so only the form knows of it.
  const [adding, setAdding] = useState(false);
  const cards = Math.min(2, named + (adding && isEdit ? 1 : 0));

  const nameOption = (slot: number, name: string) => {
    if (slot === named) setAdding(false);
    onChange({ variants, option_names: names.map((each, i) => (i === slot ? name : each)) });
  };
  const change = (next: typeof variants) => onChange({ variants: next, option_names: names });
  const add = (option: Option, value: string) => {
    const problem = valueProblem(option.values, value);
    if (!problem) change(addValue(variants, named, option.slot, value));
    return problem;
  };
  const rename = (option: Option, from: string, to: string) => {
    const problem = valueProblem(option.values.filter((value) => value !== from), to);
    if (!problem) change(renameValue(variants, named, option.slot, from, to));
    return problem;
  };
  const remove = (slot: number) => {
    if (slot >= named) return setAdding(false);
    const next = removeOption(names, variants, slot);
    onChange({ variants: next.variants, option_names: next.optionNames });
  };

  if (!isEdit && cards === 0) return null;

  return (
    <div className="mb-5 rounded-2xl border border-slate-100 bg-white p-5 shadow-xs" data-err={errors.option_names ? true : undefined}>
      <Label>Options</Label>
      <p className="mb-3 text-xs text-slate-500">
        For a product that comes in sizes, colours or the like: name the option and add each value once. A variant is made for
        every combination.
      </p>
      {Array.from({ length: cards }, (_, slot) => {
        const option = options[slot] ?? { slot, name: names[slot], values: [] };
        return (
          <OptionCard
            key={slot}
            option={option}
            waitsFor={slot === 1 && !options[0]?.values.length ? names[0] : undefined}
            locked={holdsSecondOption(variants, named, slot)}
            isEdit={isEdit}
            error={!!errors.option_names}
            onName={(name) => nameOption(slot, name)}
            onAdd={(value) => add(option, value)}
            onRename={(from, to) => rename(option, from, to)}
            onRemoveValue={(value) => change(removeValue(variants, named, slot, value))}
            onRemove={() => remove(slot)}
          />
        );
      })}
      {isEdit && !adding && cards < 2 && (
        <button type="button" onClick={() => setAdding(true)}
          className="flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-semibold text-slate-500 transition hover:bg-slate-100 hover:text-slate-800">
          <Plus className="h-4 w-4" /> Add option
        </button>
      )}
      <FieldError error={errors.option_names} />
    </div>
  );
}
