import { useQueryClient } from '@tanstack/react-query'
import { useCallback, useEffect, useMemo, useRef, useState } from 'react'

import { isUserRole, type Profile, type UserRole } from '@/lib/db'
import type { DemoKind } from '@/lib/demo'
import { supabase } from '@/lib/supabase'

import { AuthContext, type AuthState } from './auth-context'

async function fetchProfile(userId: string): Promise<Profile | null> {
  const { data, error } = await supabase.from('profiles').select('*').eq('id', userId).maybeSingle()

  // RLS returns no row rather than an error for a user without a profile, so a null `data`
  // with no error is the normal "no access" case.
  if (error) throw error
  if (!data) return null
  // The database only allows admin or viewer, but a role this app doesn't know means no
  // access, never a guess.
  return isUserRole(data.role) ? { ...data, role: data.role } : null
}

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [loading, setLoading] = useState(true)
  const [userId, setUserId] = useState<string | null>(null)
  const [email, setEmail] = useState<string | null>(null)
  const [isAnonymous, setIsAnonymous] = useState(false)
  const [profile, setProfile] = useState<Profile | null>(null)
  const [profileError, setProfileError] = useState(false)
  // Bumped by retryProfile() to run the effect's session read again.
  const [attempt, setAttempt] = useState(0)
  // Each person sees only their own company. When the signed-in user changes (sign-out, or
  // someone else signs in on the same laptop), everything cached for the last one is dropped,
  // so nothing of one company shows to the next person.
  const queryClient = useQueryClient()
  const lastUser = useRef<string | null>(null)

  const retryProfile = useCallback(() => {
    setLoading(true)
    setAttempt((n) => n + 1)
  }, [])

  useEffect(() => {
    let cancelled = false

    async function applySession(id: string | null, mail: string | null, anon: boolean) {
      if (cancelled) return
      if (id !== lastUser.current) {
        queryClient.clear()
        lastUser.current = id
      }
      setUserId(id)
      setEmail(mail)
      setIsAnonymous(anon)
      setProfileError(false)
      if (!id) {
        setProfile(null)
        setLoading(false)
        return
      }
      try {
        const row = await fetchProfile(id)
        if (!cancelled) setProfile(row)
      } catch {
        // An unreadable profile is not "no profile": a dropped connection must not tell a
        // real user to ask IT for access. Nobody gets in, and the screen offers a retry.
        if (!cancelled) {
          setProfile(null)
          setProfileError(true)
        }
      } finally {
        if (!cancelled) setLoading(false)
      }
    }

    supabase.auth.getSession().then(({ data }) => {
      const u = data.session?.user
      void applySession(u?.id ?? null, u?.email ?? null, !!u?.is_anonymous)
    })

    const { data: sub } = supabase.auth.onAuthStateChange((_event, session) => {
      setLoading(true)
      const u = session?.user
      void applySession(u?.id ?? null, u?.email ?? null, !!u?.is_anonymous)
    })

    return () => {
      cancelled = true
      sub.subscription.unsubscribe()
    }
  }, [attempt, queryClient])

  const signIn = useCallback(async (mail: string, password: string) => {
    const { error } = await supabase.auth.signInWithPassword({ email: mail, password })
    if (error) throw error
  }, [])

  // The demo (phase 5): an anonymous sign-in, then a sandbox company of the visitor's own. The
  // profile is read again once the company exists.
  const startDemo = useCallback(
    async (kind: DemoKind) => {
      const { data } = await supabase.auth.getSession()
      if (!data.session) {
        const { error } = await supabase.auth.signInAnonymously()
        if (error) throw error
      }
      const { error } = await supabase.rpc('start_demo', { p_kind: kind })
      if (error) throw error
      retryProfile()
    },
    [retryProfile],
  )

  const setDemoRole = useCallback(
    async (role: UserRole) => {
      const { error } = await supabase.rpc('set_demo_role', { p_role: role })
      if (error) throw error
      queryClient.clear()
      retryProfile()
    },
    [queryClient, retryProfile],
  )

  const signOut = useCallback(async () => {
    const { error } = await supabase.auth.signOut()
    if (error) throw error
    queryClient.clear()
  }, [queryClient])

  const value = useMemo<AuthState>(
    () => ({
      loading,
      userId,
      email,
      isAnonymous,
      profile,
      profileError,
      retryProfile,
      signIn,
      signOut,
      startDemo,
      setDemoRole,
    }),
    [
      loading,
      userId,
      email,
      isAnonymous,
      profile,
      profileError,
      retryProfile,
      signIn,
      signOut,
      startDemo,
      setDemoRole,
    ],
  )

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}
