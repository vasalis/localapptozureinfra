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

## Ask for Container Registry, why is it missing?

Looking the architectural diagram , I see no container registries. Can you explain how the CI/CD pipeline is going to work?

## Add Container Registry to the architecture.

I would like to use Azure Conainer Registry, so I use a specific version of OpenClaw and also I can add my code checks as well. 
Please update the architecture to depict this change, in both high-level and detailed versions.

## Go ahead with the implementation

Now, please go ahead and do the following:

Create the instructions for the dedicated Azure AVM Bicep agent to use to create the IAC scripts. This agent should have everyhing needed in order to create a complete IAC scripts that will create the designed Azure Architecture. This part will contain only Azure infrastructure information, nothing related to deploying the solution to the environment. However, it should address the part of the EntraID and creating and configuring everything needed for this part as well.
Let me know which is the file that holds the instructions.

## Follow up instructions

Make sure you instruct the agent to have a specific bicep output, in a specific folder with specific naming.

## Create bicep

Have instructions.md on the context.
Please go ahead and implement your instructions.

## Parallel action with Copilot CLI

Please go ahead and create GitHub Actions that do the following: 
1. Create the Azure enviroment
2. Deploy OpenClaw using Azure Container Registry.

## Infra gaps

My end goal is to have a 100% fully automated deployment procedure that I can either run locally from my pc or using some CI/CD pipeline like GitHub actions.
I am not sure that the Bicep modules and scripts created are covering a 100% fully automated deployment.
I am concerned especially about the App Registration and how it is addressed, please focus on this as well.
Please check if there is anything missing for a fully automated deployment, and do a thorough but short analysis on the gaps.

## App Registration Handling

Before implementing the changes describe how you are going to handle the App Registration creation in relation to the things missing.

-> yes, go ahead and implement it.

## Deploy Manually

Lets try to deploy the infrastructure from my pc, please use the terminal to follow the suggested workflow.
I will login in Azure you, ask me in case you would like me to do some actions on your behalf.

## Wrong Application, OpenWebUI vs OpenClaw.

I can see that the application that is being deployed is OpenWebUI and not OpenClaw (https://github.com/openclaw/openclaw).
Please do the following:

1. Review git history and figure out where the glitch took place.
2. The implementation is using as an argument the public docker image to be used, right? If I just change the url of the docker image will everything work? if so, please propose the command.