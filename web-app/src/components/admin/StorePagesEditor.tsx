import { useEffect, useState } from 'react';
import { ArrowDown, ArrowUp, Plus, Trash2 } from 'lucide-react';
import { toast } from 'react-toastify/unstyled';
import Button from '../ui/Button';
import { storePagesApi, type FaqEntry } from '../../api/storePages';
import { apiErrorMessage } from '../../utils/apiError';

// The same limits as the server (StorePage).
const ABOUT_LIMIT = 10_000;
const FAQ_LIMIT = 30;
const QUESTION_LIMIT = 200;
const ANSWER_LIMIT = 2000;

const fieldClass = 'w-full rounded-lg border border-neutral-300 px-3 py-2 text-sm';

/** The store's About and FAQ pages (Admin › Online store › Pages). A page with nothing in it isn't published or linked. */
export default function StorePagesEditor() {
    const [about, setAbout] = useState('');
    const [faq, setFaq] = useState<FaqEntry[]>([]);
    const [loading, setLoading] = useState(true);
    const [saving, setSaving] = useState(false);

    useEffect(() => {
        // A load answered after this one was dropped (React runs it twice in development) must not
        // overwrite what the owner has typed since.
        let current = true;
        storePagesApi.get()
            .then((pages) => {
                if (!current) return;
                setAbout(pages.about);
                setFaq(pages.faq);
            })
            .catch((error) => current && toast.error(apiErrorMessage(error, "Couldn't load the pages")))
            .finally(() => current && setLoading(false));
        return () => {
            current = false;
        };
    }, []);

    const changeEntry = (index: number, changes: Partial<FaqEntry>) =>
        setFaq((current) => current.map((entry, i) => (i === index ? { ...entry, ...changes } : entry)));
    const moveEntry = (index: number, by: -1 | 1) =>
        setFaq((current) => {
            const next = [...current];
            [next[index], next[index + by]] = [next[index + by], next[index]];
            return next;
        });

    const save = async (e: React.FormEvent) => {
        e.preventDefault();
        if (faq.some((entry) => entry.question.trim() === '' !== (entry.answer.trim() === ''))) {
            return toast.error('Each question needs an answer, and each answer a question.');
        }
        setSaving(true);
        try {
            const saved = await storePagesApi.save({ about: about.trim(), faq: faq.filter((entry) => entry.question.trim() || entry.answer.trim()) });
            setAbout(saved.about);
            setFaq(saved.faq);
            toast.success('Pages saved');
        } catch (error) {
            toast.error(apiErrorMessage(error, "Couldn't save the pages"));
        } finally {
            setSaving(false);
        }
    };

    if (loading) return <p className="text-sm text-neutral-500">Loading…</p>;

    return (
        <form onSubmit={save} className="space-y-8 max-w-3xl">
            <section className="space-y-2">
                <h2 className="text-lg font-semibold text-neutral-900">About us</h2>
                <p className="text-sm text-neutral-500">Plain text, shown at /about and linked in the footer. Leave it empty for no About page.</p>
                <label htmlFor="about-text" className="sr-only">About us text</label>
                <textarea id="about-text" value={about} onChange={(e) => setAbout(e.target.value)} maxLength={ABOUT_LIMIT} rows={8} className={fieldClass} />
            </section>

            <section className="space-y-3">
                <h2 className="text-lg font-semibold text-neutral-900">Frequently asked questions</h2>
                <p className="text-sm text-neutral-500">Shown at /faq and linked in the footer, in this order. Up to {FAQ_LIMIT} questions. With none, there is no FAQ page.</p>
                {faq.map((entry, index) => (
                    <div key={index} className="space-y-2 rounded-xl border border-neutral-200 bg-white p-4">
                        <label className="block text-sm font-medium text-neutral-700">
                            Question {index + 1}
                            <input value={entry.question} onChange={(e) => changeEntry(index, { question: e.target.value })} maxLength={QUESTION_LIMIT} className={`${fieldClass} mt-1`} />
                        </label>
                        <label className="block text-sm font-medium text-neutral-700">
                            Answer
                            <textarea value={entry.answer} onChange={(e) => changeEntry(index, { answer: e.target.value })} maxLength={ANSWER_LIMIT} rows={3} className={`${fieldClass} mt-1`} />
                        </label>
                        <div className="flex gap-2">
                            <Button type="button" size="sm" variant="outline" disabled={index === 0} onClick={() => moveEntry(index, -1)} aria-label={`Move question ${index + 1} up`}><ArrowUp className="w-4 h-4" /></Button>
                            <Button type="button" size="sm" variant="outline" disabled={index === faq.length - 1} onClick={() => moveEntry(index, 1)} aria-label={`Move question ${index + 1} down`}><ArrowDown className="w-4 h-4" /></Button>
                            <Button type="button" size="sm" variant="outline" onClick={() => setFaq((current) => current.filter((_, i) => i !== index))} aria-label={`Remove question ${index + 1}`}><Trash2 className="w-4 h-4" /></Button>
                        </div>
                    </div>
                ))}
                <Button type="button" variant="outline" disabled={faq.length >= FAQ_LIMIT} onClick={() => setFaq((current) => [...current, { question: '', answer: '' }])} leftIcon={<Plus className="w-4 h-4" />}>
                    Add a question
                </Button>
            </section>

            <div className="flex justify-end border-t border-neutral-100 pt-4">
                <Button type="submit" isLoading={saving} disabled={saving}>Save pages</Button>
            </div>
        </form>
    );
}
