import { useNavigate } from 'react-router'

import { Button } from '@/components/ui/button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'

import { useAuth } from './useAuth'

/** Shown to a logged-in user who has no `profiles` row. They can see nothing else. */
export function NoAccessPage() {
  const { email, isAnonymous, signOut } = useAuth()
  const navigate = useNavigate()

  // A demo visitor whose company has been removed (after 24 hours), or never made.
  if (isAnonymous) {
    return (
      <div className="flex min-h-dvh items-center justify-center p-4">
        <Card className="w-full max-w-sm">
          <CardHeader>
            <CardTitle>Your demo company has gone</CardTitle>
            <CardDescription>
              Demo companies are removed after 24 hours. Start a new one to keep trying SAN.
            </CardDescription>
          </CardHeader>
          <CardContent>
            <Button
              className="w-full"
              onClick={() => void signOut().then(() => navigate('/login', { replace: true }))}
            >
              Start a new demo
            </Button>
          </CardContent>
        </Card>
      </div>
    )
  }

  return (
    <div className="flex min-h-dvh items-center justify-center p-4">
      <Card className="w-full max-w-sm">
        <CardHeader>
          <CardTitle>Ask IT for access</CardTitle>
          <CardDescription>
            You are signed in{email ? ` as ${email}` : ''}, but this account has not been given
            access to this app yet. Please ask your IT admin to set it up.
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Button variant="outline" className="w-full" onClick={() => void signOut()}>
            Sign out
          </Button>
        </CardContent>
      </Card>
    </div>
  )
}
