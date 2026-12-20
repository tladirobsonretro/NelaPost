'use client'

import {useEffect,useState} from 'react'
import {usePathname,useRouter} from 'next/navigation'
import {createClient} from '../lib/supabase-browser'

export default function BusinessAccessGuard({children}:{children:React.ReactNode}){
 const pathname=usePathname(),router=useRouter()
 const [checkedPath,setCheckedPath]=useState('')
 const [error,setError]=useState('')
 useEffect(()=>{
  let live=true
  setCheckedPath('')
  setError('')
  const check=async()=>{
   try{
    const db=createClient()
    const {data:{user},error:authError}=await db.auth.getUser()
    if(!live)return
    if(authError)throw authError
    if(!user){setCheckedPath(pathname);return}
    const {data:member,error:memberError}=await db.from('business_members').select('role').ilike('email',user.email||'').eq('active',true).limit(1).maybeSingle()
    if(!live)return
    if(memberError)throw memberError
    const posOnly=['pos_operator','staff','viewer'].includes(member?.role||'')
    if(posOnly&&pathname!=='/business'&&pathname!=='/business/'){
     router.replace('/business')
     return
    }
    setCheckedPath(pathname)
   }catch(e){
    if(!live)return
    setError(e instanceof Error?e.message:'Account permissions could not be verified.')
    setCheckedPath(pathname)
   }
  }
  if(['/login','/privacy','/privacy-policy','/terms','/terms-of-service','/about'].includes(pathname)){setCheckedPath(pathname);return()=>{live=false}}
  void check()
  return()=>{live=false}
 },[pathname,router])
 if(checkedPath!==pathname)return <main style={{minHeight:'100vh',display:'grid',placeItems:'center',padding:24,fontFamily:'Arial,sans-serif',color:'#555'}}>Checking account permissions…</main>
 if(error)return <main style={{minHeight:'100vh',display:'grid',placeItems:'center',padding:24,fontFamily:'Arial,sans-serif',color:'#333'}}><section style={{maxWidth:420,textAlign:'center'}}><h2>We could not verify your access</h2><p style={{color:'#666'}}>{error}</p><button onClick={()=>window.location.reload()} style={{padding:'10px 16px',border:0,borderRadius:8,background:'#087F5B',color:'#fff',fontWeight:700}}>Try again</button></section></main>
 return <>{children}</>
}
