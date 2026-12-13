'use client'

import { useEffect, useState } from 'react'
import { createClient } from '../lib/supabase-browser'

type EvidenceRecord = {
  id: string
  business_date: string
  amount: number
  source: 'Paper' | 'Spreadsheet' | 'Other'
  notes: string
  storage_path: string
  original_file_name: string
  mime_type: string
  file_size: number
  created_by_email: string
  created_at: string
}

const panel: React.CSSProperties = { background: '#fff', border: '1px solid #e3eaf3', borderRadius: 12, padding: 18, minWidth: 0 }
const field: React.CSSProperties = { display: 'block', width: '100%', boxSizing: 'border-box', padding: 11, border: '1px solid #d9e2ef', borderRadius: 8, marginTop: 6, fontSize: 14, background: '#fff' }
const money = (value: number) => new Intl.NumberFormat('en-ZA', { style: 'currency', currency: 'ZAR' }).format(Number(value || 0))
const dateToday = () => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Johannesburg', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date())

export default function ExternalSalesRecords({ businessId }: { businessId: string }) {
  const db = createClient()
  const [records, setRecords] = useState<EvidenceRecord[]>([])
  const [businessDate, setBusinessDate] = useState(dateToday())
  const [amount, setAmount] = useState('')
  const [source, setSource] = useState<'Paper' | 'Spreadsheet' | 'Other'>('Paper')
  const [notes, setNotes] = useState('')
  const [file, setFile] = useState<File | null>(null)
  const [loading, setLoading] = useState(false)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')

  const loadRecords = async () => {
    setLoading(true)
    const { data, error } = await db.from('business_external_sales_records')
      .select('id,business_date,amount,source,notes,storage_path,original_file_name,mime_type,file_size,created_by_email,created_at')
      .eq('business_id', businessId)
      .order('business_date', { ascending: false })
      .order('created_at', { ascending: false })
      .limit(250)
    if (error) setMessage('Could not load external records: ' + error.message)
    else setRecords((data || []) as EvidenceRecord[])
    setLoading(false)
  }

  useEffect(() => { void loadRecords() }, [businessId])

  const saveRecord = async () => {
    if (!businessDate || !amount || !Number.isFinite(Number(amount)) || Number(amount) <= 0) {
      setMessage('Enter the sales date and a total greater than R0.')
      return
    }
    if (!file) {
      setMessage('Attach the original photo, scan or PDF so the amount has supporting evidence.')
      return
    }
    if (file.size > 15 * 1024 * 1024) {
      setMessage('The file is larger than 15 MB. Please use a smaller image or PDF.')
      return
    }
    const allowed = ['image/jpeg', 'image/png', 'image/webp', 'application/pdf']
    if (!allowed.includes(file.type)) {
      setMessage('Use a JPG, PNG, WEBP image or PDF.')
      return
    }
    setBusy(true)
    setMessage('')
    let storagePath = ''
    try {
      const { data: authData, error: authError } = await db.auth.getUser()
      if (authError || !authData.user) throw new Error('Please sign in again before uploading.')
      const safeName = file.name.normalize('NFKD').replace(/[^a-zA-Z0-9._-]+/g, '-').slice(-100) || 'sales-evidence'
      storagePath = businessId + '/' + businessDate + '/' + crypto.randomUUID() + '-' + safeName
      const { error: uploadError } = await db.storage.from('business-sales-evidence').upload(storagePath, file, { contentType: file.type, upsert: false })
      if (uploadError) throw uploadError
      const { error: insertError } = await db.from('business_external_sales_records').insert({
        business_id: businessId,
        business_date: businessDate,
        amount: Number(Number(amount).toFixed(2)),
        source,
        notes: notes.trim(),
        storage_path: storagePath,
        original_file_name: file.name,
        mime_type: file.type,
        file_size: file.size,
        created_by: authData.user.id,
        created_by_email: authData.user.email || ''
      })
      if (insertError) {
        await db.storage.from('business-sales-evidence').remove([storagePath])
        storagePath = ''
        throw insertError
      }
      setAmount('')
      setNotes('')
      setFile(null)
      const picker = document.getElementById('external-sales-evidence-file') as HTMLInputElement | null
      if (picker) picker.value = ''
      setMessage('External sales record saved with its original evidence.')
      await loadRecords()
    } catch (error) {
      setMessage('Record not saved: ' + (error instanceof Error ? error.message : String(error)))
    } finally {
      setBusy(false)
    }
  }

  const openEvidence = async (record: EvidenceRecord) => {
    const { data, error } = await db.storage.from('business-sales-evidence').createSignedUrl(record.storage_path, 60)
    if (error || !data?.signedUrl) {
      setMessage('Could not open evidence: ' + (error?.message || 'No secure link was returned.'))
      return
    }
    window.open(data.signedUrl, '_blank', 'noopener,noreferrer')
  }

  const deleteRecord = async (record: EvidenceRecord) => {
    if (!window.confirm('Delete this external sales record and its uploaded evidence?')) return
    setBusy(true)
    const { error } = await db.from('business_external_sales_records').delete().eq('id', record.id).eq('business_id', businessId)
    if (error) {
      setMessage('Record was not deleted: ' + error.message)
      setBusy(false)
      return
    }
    const { error: fileError } = await db.storage.from('business-sales-evidence').remove([record.storage_path])
    setMessage(fileError ? 'Record deleted, but its file could not be removed: ' + fileError.message : 'Record and evidence deleted.')
    await loadRecords()
    setBusy(false)
  }

  return <div style={{ display: 'grid', gap: 16 }}>
    <section style={panel}>
      <h2 style={{ margin: '0 0 6px', fontSize: 19 }}>Add an external sales record</h2>
      <p style={{ margin: '0 0 16px', color: '#68707b', fontSize: 13, lineHeight: 1.6 }}>Use this when sales were written on paper or recorded outside NelaPost. Add the combined amount and attach the original evidence. This does not create individual POS transactions.</p>
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit,minmax(min(100%,180px),1fr))', gap: 12 }}>
        <label style={{ fontSize: 12, fontWeight: 650 }}>Sales date<input type="date" value={businessDate} onChange={e => setBusinessDate(e.target.value)} style={field}/></label>
        <label style={{ fontSize: 12, fontWeight: 650 }}>Total sales (R)<input type="number" min="0.01" step="0.01" value={amount} onChange={e => setAmount(e.target.value)} placeholder="e.g. 267.00" style={field}/></label>
        <label style={{ fontSize: 12, fontWeight: 650 }}>Record source<select value={source} onChange={e => setSource(e.target.value as typeof source)} style={field}><option>Paper</option><option>Spreadsheet</option><option>Other</option></select></label>
      </div>
      <label style={{ display: 'block', marginTop: 13, fontSize: 12, fontWeight: 650 }}>Evidence file<input id="external-sales-evidence-file" type="file" accept="image/jpeg,image/png,image/webp,application/pdf" onChange={e => setFile(e.target.files?.[0] || null)} style={field}/></label>
      <small style={{ display: 'block', color: '#68707b', marginTop: 6 }}>JPG, PNG, WEBP or PDF · maximum 15 MB. Keep the original paper record where possible.</small>
      <label style={{ display: 'block', marginTop: 13, fontSize: 12, fontWeight: 650 }}>Notes (optional)<textarea value={notes} onChange={e => setNotes(e.target.value)} rows={3} placeholder="e.g. Total transcribed from the end-of-day handwritten sheet." style={{ ...field, resize: 'vertical' }}/></label>
      <button type="button" onClick={() => void saveRecord()} disabled={busy} style={{ marginTop: 14, padding: '12px 16px', border: 0, borderRadius: 8, background: '#087F5B', color: '#fff', fontWeight: 750, cursor: busy ? 'wait' : 'pointer', opacity: busy ? .65 : 1 }}>{busy ? 'Saving…' : 'Save external record'}</button>
      {message && <p role="status" style={{ margin: '12px 0 0', fontSize: 13, color: message.includes('saved') || message.includes('deleted') ? '#087F5B' : '#a33a32' }}>{message}</p>}
    </section>
    <section style={panel}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}><div><h2 style={{ margin: 0, fontSize: 19 }}>Recorded external sales</h2><p style={{ margin: '5px 0 0', fontSize: 12, color: '#68707b' }}>Evidence stays private to authorised business members.</p></div><button type="button" onClick={() => void loadRecords()} disabled={loading} style={{ padding: '9px 12px', border: '1px solid #cbd8ec', borderRadius: 8, background: '#fff', color: '#087F5B', fontWeight: 700 }}>{loading ? 'Refreshing…' : 'Refresh'}</button></div>
      {records.length === 0 ? <p style={{ padding: 14, background: '#f7fbf8', borderRadius: 8, color: '#68707b', fontSize: 13 }}>{loading ? 'Loading records…' : 'No external sales records have been uploaded yet.'}</p> : <div style={{ display: 'grid', gap: 9, marginTop: 13 }}>{records.map(record => <article key={record.id} style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 12, flexWrap: 'wrap', padding: 13, border: '1px solid #e7ece8', borderRadius: 9 }}><div style={{ minWidth: 0, flex: 1 }}><strong>{new Date(record.business_date + 'T12:00:00').toLocaleDateString('en-ZA', { day: 'numeric', month: 'short', year: 'numeric' })} · {money(Number(record.amount))}</strong><div style={{ marginTop: 4, fontSize: 12, color: '#68707b' }}>{record.source} · {record.original_file_name} · {(record.file_size / 1024 / 1024).toFixed(2)} MB</div>{record.notes && <p style={{ margin: '6px 0 0', fontSize: 12, color: '#4b5563' }}>{record.notes}</p>}<small style={{ display: 'block', marginTop: 5, color: '#8a929b' }}>Added by {record.created_by_email || 'business member'} · {new Date(record.created_at).toLocaleString('en-ZA')}</small></div><div style={{ display: 'flex', gap: 7, flexWrap: 'wrap' }}><button type="button" onClick={() => void openEvidence(record)} style={{ padding: '8px 11px', border: '1px solid #cbd8ec', borderRadius: 8, background: '#fff', color: '#087F5B', fontWeight: 700 }}>View evidence</button><button type="button" disabled={busy} onClick={() => void deleteRecord(record)} style={{ padding: '8px 11px', border: '1px solid #f0d1cf', borderRadius: 8, background: '#fff', color: '#a33a32', fontWeight: 700 }}>Delete</button></div></article>)}</div>}
    </section>
  </div>
}
