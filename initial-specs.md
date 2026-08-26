# Purpose
This is a Goodreads replacement that will just be for my own personal use. It should be a lightweight native swift application for iOS that I will use on my iPhone. The "server" will be my own home server, a mac mini, but I'll be building this on my macbook.
# Models
### Books
Using a ISBN public API is the method by which we are going to aim to find our books and all the info we need for them. We need cover, title, author, publishedDate, publisher, bookBlurb, ISBN, and pageCount. We will also keep our own "dateAdded" which is the date the book was added, and should be editable.
### Sessions
The main functionality of the app is these reading sessions. Here is how they work. Sessions have fields like startDate, finishDate, didNotFinish (which is true if the user marks it "did not finish"), rating (from 1-5 by .5 increments), review, and didNotFinishReason. I start a reading session for a book by clicking a button that says "Start reading" on the BookDetails page. This starts a new session and logs the start date. 
- When the user marks the book "completed", the end date is logged and the user is prompted to rate and write a review, both of which are optional. This ends the session. 
- If a user has an active session and then marks the book "did not finish", there is no finishDate logged, and didNotFinish is marked true. The user is prompted to write a didNotFinishReason
Whether or not a book has an active session is going to determine a few things on the BookDetails page.
Current and past sessions for a book appear on the BookDetails page and can be edited or deleted at any time.
# Screens
### Tab bar
There should be three items in the tab bar as explained below:
"Home" will be the first view the user sees when opening the app
"Add" will just be a "+" button that triggers a full screen search setup, where I will search for books
"Library" will be where all the books I've read or am reading will be shown
### Home tab
If a book is currently being read, I want a "Currently reading" card at the top of the home page. Under this will be three sections titled 
"Finished", "Want to Read", and "Did not finish". These sections will have a title and a horizontally scrolling container for the books themselves
### Add tab
Clicking the "+" will open a full screen search page, with the keyboard open and the search field instantly focused so we can start searching quickly. We will need to connect to an ISBN API to search for books, which I'm assuming is what Goodreads does. Added books go straight to "want to read"
### Library tab
This can be placeholder for now, we'll work on this later
### BookDetails
This is the page that will show all the book details and let me interact with the book. All book info should be shown here. There should be a button that says a few different things based on whether or not the book has an active session. The button has a main action if pressed, and a dropdown that appears if a downwards carrot is pressed.
- If the book has no active session, the button says "Start reading" and the dropdown options are "Want to read" and "Already read"
- If the book has an active session, the button says "I'm finished", and the dropdown option is "Stop reading"
- If the book has a past session logged, the button says "Read again" and the dropdown option is "Want to read"