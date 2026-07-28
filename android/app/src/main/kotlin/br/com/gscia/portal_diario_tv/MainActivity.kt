package br.com.gscia.portal_diario_tv

import android.os.Bundle
import android.view.View
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Fire TV: garante que a Activity Flutter recebe D-pad/OK.
        window.decorView.apply {
            isFocusable = true
            isFocusableInTouchMode = true
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
            post { requestFocus() }
        }
    }

    override fun onResume() {
        super.onResume()
        window.decorView.requestFocus()
    }
}
