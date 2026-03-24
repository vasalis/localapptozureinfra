# Scope of Work / Idea.

The idea is deploy OpenClaw on Azure, but locking it down on specific EntraID users.
Making sure Azure Cloud best practices are followed.

## Initial Prompt

I am looking to deploy OpenClaw (https://github.com/openclaw/openclaw) on Azure. I have the following requirements:

1. I need the Azure architecture to follow Azure Cloud Best practices.
2. I need to lock down the service, so only specific EntraID users have access.

Please do the following:

1. Create a project structure for this specific project. Make sure you keep seperate the architecture part and the implemtation part.
2. Suggest the best Azure architecture for this. If there are more than one options to do this, make a table with the pros and cons and let me decide before you continue.
3. Once, we decide on the architecture, create a Mermaid diagram, showing the complete architecture.

In case that you are not sure about something, please ask me so I can point you to the correct direction.

## Subsequent Prompt

I am between option A and option B, but,
I have zero understanding on what Entra ID auth is and how this implementation will achieve the required authentication.
Moreover, I don't know anything on how to implement this.
Can you please elaborate on how this will be implemented and how it aligns with my initial requirements?

## Go ahead Prompt

Go ahead with the Container App option. Make sure you create a complete Mermaid Azure Architectural Diagram.
Before you go ahead with the implementation let me review the architectural diagram.

## Ask for a more high level Architecural Diagram

I saw the diagram is too detailed, can you create a more high level one, which basic Azure components?